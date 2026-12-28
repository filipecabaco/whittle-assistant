# Whittle Assistant

Panels of widgets and a chat, on [Whittle](https://github.com/filipecabaco/whittle)'s models on your Mac. Whittle is the harness for small local models; the assistant is one command, `whittle-assistant`, a page at `http://127.0.0.1:4749`, a Mac app, and a Raycast extension. It only talks to Whittle through its public interfaces: the `whittle` command, mostly with `--json` output, and ACP (`whittle acp`). It never reaches into Whittle's internals.

Website: https://filipecabaco.github.io/whittle-assistant/

## Install

On a Mac with Apple silicon:

```sh
curl -fsSL https://filipecabaco.github.io/whittle-assistant/install.sh | sh
```

The [script](site/install.sh) checks that Whittle answers. If Whittle isn't installed, it offers to run [Whittle's installer](https://filipecabaco.github.io/whittle/#install) first; then run `whittle setup` for the models. It downloads the latest release, checks each file's SHA-256, and puts the Mac app, Whittle Assistant, in `~/Applications` and the `whittle-assistant` command next to `whittle`. With [Raycast](https://www.raycast.com) on the Mac, it also puts the extension in `~/.local/share/whittle-assistant/raycast` and has Raycast import it; Raycast asks first. If nothing opens, run Import Extension in Raycast and choose that folder. Raycast keeps its own copy, so run the installer again to update everything. `WHITTLE_ASSISTANT_VERSION=v0.1.N` picks a release, `WHITTLE_ASSISTANT_APPS=DIR` puts the app elsewhere, and `WHITTLE_ASSISTANT_APP=no` leaves it out.

Then:

```sh
whittle-assistant open
```

### Coming from whittle-apps

The assistant was called `whittle-apps`, and its widgets were micro apps, made with `whittle-micro` before that. The installer moves what's in `~/.local/share/whittle-apps` to `~/.local/share/whittle-assistant`, leaving anything the new folder already has a copy of where it is (and saying so), and renames its `micro` folder to `widgets`. It removes the old `whittle-apps` and `whittle-micro` commands; `whittle-assistant` replaces both.

## One command

```sh
whittle-assistant open               # the assistant: the app if it's installed, otherwise the browser
whittle-assistant open --browser     # the browser, even with the app installed
whittle-assistant serve              # serve it at http://127.0.0.1:4749 (--idle MINUTES, 0: never stop)
whittle-assistant chat "TEXT"        # ask in the chat from a terminal (--json)
whittle-assistant widget ...         # widgets, below
whittle-assistant panel ...          # panels: list, add, rename, remove
whittle-assistant status             # what's installed: Whittle, the Raycast extension, widgets, and whether it's serving
whittle-assistant raycast            # have Raycast import the extension again (Raycast asks first)
whittle-assistant version
```

`open` starts the server if it isn't running. The server stops after an hour unused.

Everything is kept in `~/.local/share/whittle-assistant` (`WHITTLE_ASSISTANT_HOME`):

- `widgets/`: one JSON file per widget (`WHITTLE_WIDGETS_HOME` moves it).
- `panel.json`: the panels, each with its name, its widgets in order, their sizes and which are hidden.
- `raycast/`: the extension, as the installer put it.
- `key`: written while the assistant serves, readable only by you, for the Raycast extension.

## Panels

A panel is a named set of widgets, such as "My Machine", "Docker" or "Work", each asking one of Whittle's models. `whittle-assistant open` shows the first, and the sidebar lists them all, with New panel at the end. Press a section's name, Panels or Whittle, to fold it. The button at the top of the sidebar (⌃⌘S in the Mac app) hides the whole of it.

On a Mac, drag a widget to move it, at any time: the others make room as you go, and Escape puts it back. Drop it on a panel in the sidebar to move it there. Drag its bottom right corner to resize it. Right-click it, or press its … button, to refresh it, resize it, change it in the chat, hide it or remove it.

Press Edit to rename a panel or remove it, and to set the rest: how many of the panel's 6 columns and up to 3 rows it takes and how often it asks again. Earlier and Later move a widget without dragging, and Change in chat changes how it looks. Removing a panel doesn't remove its widgets: they move to the first panel. From a terminal:

```sh
whittle-assistant panel                         # every panel
whittle-assistant panel add "Docker"
whittle-assistant panel rename main "My Machine"
whittle-assistant widget make --panel docker "which docker containers are running"
whittle-assistant widget move containers docker
whittle-assistant widget list
whittle-assistant widget size containers 6x2      # columns x rows; wide, tall and large work too
whittle-assistant widget every containers 300     # ask again every 5 minutes
whittle-assistant widget hide containers        # show puts it back
```

A widget made in the chat lands on the panel you last looked at. One made from Raycast, or by the command without `--panel`, lands on the first.

## The chat

Chats are first in the sidebar (⌘K opens the last one in the Mac app). Each message goes where Whittle would send it: the assistant asks `whittle run --why --json` which model takes it, then runs it on that model. Lists and readings come back as tables and stats, drawn with the same components as the widgets. Any of those answers can be pinned to the panel you last looked at, which makes it a widget that asks the same model the same thing.

- "make a widget that shows which docker containers are running", or `/widget which docker containers are running`, makes a widget, as `whittle-assistant widget make` does.
- What a request ends with sets the widget up: "my battery as a gauge, every 5 minutes, small". The model is asked only for "my battery". The looks are a table, list, bar, line or area chart, pie (drawn as one bar in parts), gauge, progress bar, stats, timeline, kanban, heatmap and tags. One is used only if the answer has what it needs, such as a percentage in each row for a gauge; if not, the reply says so and the widget gets its usual design.
- "@battery as a progress bar", "@battery every 2 minutes" and "@battery wider" change it at once, with no model.
- A widget the large model made can refresh on a timer too: "@open-prs every 10 minutes", or Refresh on a Timer in its menu. The large model writes one command that gets the data, and you see it and allow it once. From then on only that command runs, word for word, with no model. "@open-prs stop refreshing" leaves it to when you ask. If no single command can get it, such as something found by reading web pages, it says so.
- Asked for something a small model's widget doesn't get, such as whether each pull request is approved, the large model writes a read-only command that gets it, which you see and allow once, in the same way. From then on the widget runs that command and no longer asks the small model.
- The time now, here or somewhere else, is a clock that keeps going. A widget made before that gets one with `whittle-assistant widget design NAME`.
- "@containers only show the names" asks the large model to rewrite that widget's tree of components. It's given the tree and what the widget gets now. The new tree is checked like any other before it's kept, and one that can't be drawn goes back to the model once, with what's wrong. If the large model sees images, it's also shown the widget: a picture of it as it is, then one of what it just drew, at its real size, so it can put right what's cut off or squashed. The page takes the pictures, and they go only to the large model. A change then takes one more answer from it.
- Typing `/` lists what can come after it. The arrows and Return pick one, more letters narrow the list, and Esc puts it away. The page's own are done at once and sent to no model: `/new`, `/widget`, `/attach`, `/rename`, `/jobs`, `/model`, `/servers`, `/settings` and so on. Then come your skills, those in the project's folders too: "/NAME what you want" has the large model use that one.
- When no small model takes a message, Whittle's large model answers, through `whittle acp`. After it has answered, what you say next goes to it too, unless the words are plainly for a small model, such as "what time is it in Tokyo": a small model sees only that one message, not the chat.
- You can type while an answer is coming. Return adds the message to a queue over the box, where you can edit it or remove it, and the up arrow in an empty box takes the last one back. When the answer is done, what's waiting goes as one message. One that starts with `/` or `@` goes on its own. Ctrl+Return (or ⌘Return) doesn't wait: it stops the answer and sends the queue with what's in the box. The assistant sends the queue, so it goes even if you've left the chat.
- Esc stops an answer, and so does Stop, which is where Send was. What Whittle was running for it ends too. The queue stays until you send it. It also stays after an answer that failed, or one that asks you to confirm something.
- A picture one of its tools gives, such as a browser's screenshot, shows in the chat as soon as it's taken, and opens large. It's kept on this Mac with the chat, and deleted with it.

The large model may add a `kit` block after its words: a tree of the kit's components, such as a table or a few stats. The assistant checks that it holds only display components (no fields, buttons or anything that runs a model) before it draws it, and draws text as text. So the reply is data and the page draws it, the idea borrowed from yaah, an app that renders UI in chat: a reply can show a table, but it can't run anything.

`whittle-assistant chat "which docker containers are running"` asks the same way from a terminal.

### Arranging panels in the chat

In the chat, the large model runs commands and changes things without asking, but for what could lose something, such as deleting a file. The chat shows what it did. That's Whittle's auto mode: with it off, in Settings, Commands, it asks each time, but for what's listed there. Widgets that refresh themselves never use it.

`models/assistant.json` is a Whittle model that knows the assistant: "a new panel called Work", "move containers to the Docker dashboard", "make battery 3 by 2", "refresh the clock every minute", "put the clock last", "hide weather", "show battery as a gauge", "rename the battery widget to Power", "remove the Travel panel". It only writes one action as JSON, such as `{"do": "position", "widget": "clock", "position": "last"}`, and runs nothing. For a size, a look or how often, it copies the person's words (`"3 by 2"`, `"bar chart"`, `"5 minutes"`), and the assistant turns them into columns and rows, a component and seconds, because Whittle only lets a writer use what's in the message. The assistant does the action, with the same checks as the page and the command, and asks before it removes anything. It passes its 41 tests on Whittle's medium model, with no training.

Add it once, and agree to it in the terminal:

```sh
whittle add models/assistant.json
```

The assistant asks it only when a message says panel, dashboard or widget, or names one that's there. Without it, the chat still makes widgets from "make a widget that…". To arrange from a terminal: `whittle-assistant widget position NAME first|last|N`, along with `move`, `size`, `hide` and `panel`.

## Looking after Whittle

**Settings**, the small icon at the bottom of the sidebar (⌘, in the Mac app, or http://127.0.0.1:4749/settings), has a tab for each part of Whittle. They show what Whittle has and how it's doing: its checks and what to run next, the models loaded now, the latest requests and how each was routed, your models, the large ones, what it missed, its learned rules and what agents remember. Overview also lists the latest sessions: open one to see its model calls, tools and agents against time, and what might be improved. Under an answer from the large model, and in a chat's menu, **Where the time went** opens the same for the chat's session, which has all of the large model's answers there. General has the theme and every Whittle setting, Commands has auto mode and the commands that are always allowed, Tokens has the [tokens](#tokens) commands may use, and MCP servers has [what gives the large model more tools](#mcp-servers).

From there you can change the settings the TUI changes, add and remove shared models, choose the default large model and its effort, unload the models, and forget missed requests, rules and memories. Each change shows what it will do and the command first, and runs only when you say yes. The server has a fixed list of these actions and checks their arguments; the chat and the models can't run them. Downloads and teaching aren't run from the page: it shows the command. A model with a lab is only added in a terminal.

It needs a Whittle with the `--json` commands for this (`check`, `large`, `settings --rows`, `rules`, `search`, `memory`, `add`, `secret` and `servers import`). With an older one, each part says to update. The iPhone app doesn't show these pages.

### Tokens

When a command or a site's API needs a token of yours, save it in Settings, Tokens: its name, such as `GITHUB_TOKEN`, the programs it can be given to and the sites it can be sent to. It's kept in your Mac's Keychain. The large model uses it by name and never sees it, and Whittle hides it in what a command prints, in what agents remember and in the rest of what it keeps. Don't paste one in the chat: the chat is saved, and the large model won't use or remember it.

For the programs and sites you named, auto mode doesn't ask. For anything else the chat asks each time, and says what the token isn't for. Having allowed a command in Commands doesn't allow it a token. **Change…** changes what one is for, or replaces it, and **Remove** takes it out of the Keychain.

The page passes what you typed straight to `whittle secret add NAME --stdin`, never in an argument, and the assistant keeps nothing of it. A widget that refreshes itself, and a scheduled job, can't use a token.

### MCP servers

An MCP server gives the large model tools of its own, such as an issue tracker's or a browser's. Settings, MCP servers lists yours, and those you have in Claude Code for all your projects, to add with one press each. Or add one by its address or the command that runs it. What it would run or connect to is shown first. A server that's a program runs on your Mac, as you.

**Sign in…** opens your browser for a web server that wants that, and **Test** connects and lists its tools. For one that takes a token, save it in Tokens and name the server there. New chats have what you've added, and so has every app that uses Whittle, as it's Whittle's own list (`whittle servers`). Widgets that refresh themselves and scheduled jobs don't.

With the orchestrator on, Whittle works out which server a question is for, so "what's assigned to me?" goes to your issue tracker.

## Widgets

`whittle-assistant widget` makes widgets: small pages that each ask one of Whittle's models on this Mac.

```sh
whittle-assistant widget make "which docker containers are running" --name containers
# Made containers, a board that runs every 30 seconds, asking docker.
# Its page shows a count and a table, with Names, Status.
whittle-assistant widget open containers      # on a page of its own
whittle-assistant widget run containers --json
```

Making one writes no code. Whittle picks the model, with `whittle run --why --json`, as it would for any request. The model's kind picks one of three tested blocks, which `--as` overrides:

- `board`, for a model that runs commands (`cli`): runs the request it was made from, and again every 30 seconds (`--every`).
- `ask`, for a model that answers (`text`, `writer`, `chain`): what you type goes to it.
- `paste`, for a model that reads text (`tool`, such as `leak-guard` or `jq`): the text goes to Whittle as a file in a folder of its own, removed afterwards. If Whittle didn't read or check all of it, the answer ends with what it left.

A board is designed from its first answer. While it's made, the assistant asks the model once, as the panel would, without `--yes`, so nothing changes. It reads the answer's shape and composes the components below, writing no code and asking no other model:

- Readings, where Whittle gives each row just a `Name` and a `Value` (battery, the time in Tokyo and Lisbon, what's using the processor): a stat for each.
- A list (containers, pods): a count, then a table whose columns are the fields Whittle chose to show, named as the command named them (`Names`, `Ready`, `Status`), the state as a badge.
- No rows, an error, or a question: the block's own look.

The widget fills the same design with every new answer. `whittle-assistant widget design NAME` designs it again from what the model answers now, and `--plain` keeps the block's look.

### Large models

Whittle sorts a request by comparing it with short ones each model takes, such as "my linear issues", so a long description of a widget finds no small model. Then the assistant asks Whittle's large model (the one `whittle large` lists as the default), through `whittle acp`:

```sh
whittle-assistant widget make "Linear counter with all the tasks assigned to me and their state if they are not done, cancelled, duplicated, etc" --name linear-tracker
# Made linear-tracker, a board that runs every 30 seconds, asking linear with "my linear issues", as the large model put it.
```

- The large model reads the description and Whittle's small models, each with a request it takes, and says which model and what short request to send it. That request is run on that model once, and kept only if the model takes it. If the model turns it down, what it said (often the commands it has) goes back to the large model once.
- A model that takes it but can't run yet, such as Linear before `whittle connect linear`, is kept, and `make` says what to do. Then `whittle-assistant widget design NAME` designs it from real data.
- When no small model can do it, the widget asks the large model itself: what you type, or paste, goes to it after the widget's own words. `--model large` builds on the large model without asking which.

Each call opens a session in an empty folder, or, in a chat, the one that chat already has, and the large model is lent a terminal (see Tools in the chat). Each call starts `whittle acp` and stops it when it's answered, so nothing is left running. It needs a large model added with `whittle large add`; without one, `make` says so. Whittle starts its engine when it's wanted, so the first answer can take a while. An answer has no time limit, as a large model on your Mac can take many minutes.

### Chats

**Projects** keep related chats and panels together. New project, in the sidebar, makes one. Its page has a brief you write (up to 8,000 characters), its folders, what's remembered of it, and its chats and panels. When the large model answers in one of its chats, it's given the brief and what's remembered, as much as fits in 6,000 characters, the newest first, and told how much was left out. Commands and the small models run in the first folder, and so does anything you pin from there. In the sidebar each project has its latest chats under it, the plus starts one there, and the chevron folds them; Chats has only those in no project. A chat or a panel moves in or out from its menu. Removing a project leaves everything else.

The large model can read the skills your other agents have, Claude Code's plugins included. Whittle chooses the one that suits what you ask, if any does, when its orchestrator is on (`whittle orchestrator on`), and the chat shows which it read.

When an answer settles something, the large model saves it to the memory every agent on this Mac shares, tagged with the project, and the chat shows what it saved, with Undo. A chat outside a project can save things too, without a tag.

It can also keep the project's brief up to date: when a chat settles the plan, or something the brief says is out of date, it changes that part. In auto mode it does so without asking, and otherwise it asks first. The chat shows what changed, with Undo, which works until the brief changes again. The name and the folders are yours to change. For this the assistant lends Whittle an MCP server of its own, at `/mcp`, with two tools: `read_project` and `change_brief`. Its token is for that one chat, and stops working once the answer is done.

**Scheduled**, in the sidebar, has everything set to happen later, or again and again: when each is next, how it last went, and all it said. New job sets one, and its menu changes it, does it now, pauses it or cancels it. You see what a job will do and its next three times before it's set. Asking in the chat works too, such as "remind me in 20 minutes to stretch". They're Whittle's own jobs, so `whittle jobs` and its TUI list the same ones, and they go on when the app is closed.

A job only looks. One the large model does either reads a single folder, such as its project's first, or looks online, never both. What it tried and wasn't allowed is listed with its answer. Two widgets go on a panel from that page: the list, and a box to type a reminder in.

In the Mac app, the notification comes from Whittle Assistant, and clicking it opens the answer. macOS asks whether the app may send notifications once you have a job. If you say no, or the app isn't open, Whittle shows them itself, and those can't be clicked.

Each chat is listed in the sidebar, the last used first, named after what you asked first: the latest 8, and Show older for 20 more at a time. The latest 200 are kept. New chat (⌥⌘N in the app) starts another. You can leave one while it's being answered and ask in another: a dot in the sidebar says which is being answered, which has a new answer, and, in orange, which is asking you something. Rename and delete them from the … button, or with a right click in the sidebar.

They're kept in `chats/` in the assistant's folder, readable only by you: the last 200 turns of each, and the last 200 chats. A chat shows its last 10 turns, with Show earlier for the rest. The single chat of earlier versions becomes the first one. What you ask from Raycast goes to a chat called From Raycast.

A chat keeps one session with the large model, so it has what it said, ran and found there before. When a small model answered in between, the large one is told what was said. Whittle keeps the session, and gives the model its latest turns, with long results to look up when they're wanted. If the session is gone, a new one is given the chat itself: up to 24,000 characters, the newest first, and how many messages were left out. Other chats' words aren't given: the model can search what was saved to memory in them.

Drop files on the chat, paste them, or pick them with the paperclip: pictures, PDFs and text files, up to 6 at a time and 25 MB each. Each shows as a small preview, and a picture you've sent opens large when you click it. They go to Whittle's large model with your question, and again with the next questions in that chat, so you can keep asking about them. With "@NAME what's wrong", they go with that change to the widget, such as a screenshot of an error it shows. From Whittle 0.1.130, macOS reads the words in a PDF or a picture, and asking only what a picture says needs no model at all. What a picture looks like takes a large model that sees images; `whittle large` says if yours does. Files are copied to `files/` in the assistant's folder and deleted with their chat. Sound and video can't be attached.

### Changing a widget

"Change in chat" on a widget opens that widget's own thread. Each change is told to the large model with every one asked before it, so you take one back by saying so. A title changes in the field above the widget while editing, or with `@name rename to …`.

A widget shows only what was drawn. If the large model answers in words alone, or with a part the widget can't draw, it's asked once more. If it still draws nothing, the table is built from the JSON its last command printed.

Memory, in Settings, shows what agents on this Mac remember, by day, with filters for effort and kind and what each follows on from.

### Tools in the chat

The large model can use Whittle's small models and run commands. With auto mode on, only what could lose something shows in the chat first; with it off, anything that changes something or goes online does. You answer Allow once, Always allow (not for what could lose something), Allow in this chat (for an MCP server's tool that auto mode asks about: that tool only, until the app is closed), or Don't allow. What is always allowed is listed in Settings under Commands (`allowed.json`), and only that runs where nobody is there to ask, such as a widget. Because any command may be approved, the assistant's sandbox no longer limits which programs it starts.

### Components and themes

Each widget is a tree of components, like [shadcn/ui](https://ui.shadcn.com)'s: `stack`, `grid`, `card`, `separator`, `tabs`, `heading`, `text`, `badge`, `alert`, `code`, `copy`, `kbd`, `avatar`, `stat`, `progress`, `gauge`, `chart`, `parts`, `heatmap`, `table`, `list`, `kanban`, `timeline`, `steps`, `checklist`, `tags`, `fields`, `clock`, `countdown`, `accordion`, `markdown`, `json`, `diff`, `tree`, `empty`, `skeleton`, `input`, `textarea`, `select`, `choice`, `button`, `result`, `updated` and `theme`. A tree is JSON: `{"type": "card", "props": {"title": "Containers"}, "children": [...]}`. Props can read the model's answer with `{{result.view.rows.length}}`, an `each` repeats a part for every row, and an `if` shows it only when a value is there.

```sh
whittle-assistant widget components                      # every component, its props and an example
whittle-assistant widget view containers > tree.json     # a widget's tree
whittle-assistant widget view containers tree.json       # give it a new one, checked first
whittle-assistant widget check tree.json                 # check a tree without keeping it
whittle-assistant widget refused                         # changes you asked for that no component can do
```

A tree is data, never code: the assistant checks every type, prop and path before keeping it, and the page draws text as text. Every widget's tree needs a `result`, so the model's answer always has somewhere to go. The gallery at `http://127.0.0.1:4749/kit` shows every component.

A `table`, `list`, `kanban` or `timeline` with `"search": true` has a search field once it has 8 rows, in a widget at least two rows tall. It finds rows with every word you type; when none has them, it shows close ones, so `ngx` finds nginx and `psotgres` postgres. `filters` adds up to 12 controls; from the fifth on, those after the third are behind a Filters button. They are: `{"label": "Only failing", "key": "tag", "is": "failed"}` is a switch, as are `not`, `has`, `above` and `below` (a number, or a size such as `"1 GB"`), and `last` and `next` (days), and with `"on": true` it starts on. `{"label": "State", "key": "tag"}` is a menu of what the rows have there. `{"label": "Repository", "key": "field.Repository", "find": true}` is a field for that one value, which takes close spellings as search does. `"many": true` instead picks several values, with how many rows have each, and `"range": true` is a from and a to, for numbers or dates. With `before` or `after`, a control goes by a part of the value: `{"label": "Owner", "key": "field.Repository", "before": "/"}` is a menu of owners. Search and filters work on the rows already on the page, so no model is asked, and answers in the chat can have them too. New tables, lists, kanbans and timelines have search; `whittle-assistant widget design NAME` gives it to one made before.

The same four take `sort` (`{"key": "date", "down": true}` is newest first), `page` (10, 25, 50 or 100 rows at a time) and `"details": true`, a button on each row for all its fields. Press a table's heading to sort by it, again to turn it round, and once more for the order it started in. Numbers, sizes and dates sort as what they are, and what's empty goes last. A table or list takes `group`, a menu of what to group by, and a table with `"pick": true` lets you choose its columns; one with `"hidden": true` starts out of sight. Raycast's pictures of a widget show all its rows, in the order they came.

When you ask for a change, the large model is given examples of what others took. If nothing in the kit can do it, it says so and suggests up to three changes that would work. What was refused is kept in `refused.json` in the assistant's folder, the last 100, readable only by you, until `whittle-assistant widget refused --clear` or until you delete every chat.

A board can have one `choice`, a switch between 2 to 8 requests: `{"type": "choice", "props": {"options": [{"label": "Running", "request": "which containers are running"}, {"label": "All", "request": "list all containers"}]}}`. All go to the widget's own model, and the server takes only those in the tree. Your filters, order, grouping, columns and choice are remembered in that browser or app; what you search for isn't.

A web address in an answer is a link, and opens in your browser. A row that comes with an address, such as a pull request, is opened from its title, which has a small arrow, and a column that only repeats the address is left out. Right-click a link in a widget to open or copy it. Only `http` and `https` addresses are links, the real one shows when you point at it, and a label that names another site is replaced by the address. The Mac app's window shows only the assistant's pages, so its server opens the link (`POST /api/open`, with the page's key).

Pages follow the Mac's light or dark setting. Settings, or the `theme` component, switches between System, Light and Dark, and the browser keeps the choice. On a Mac the pages use the system's type, colours and controls (`cli/priv/kit/mac.css`); in the iPhone app, and in a narrow window, they keep Whittle's own (`kit.css`).

### The server

When a command would change something, the widget shows what would run, and runs it with `--yes` only once you agree. The server listens on 127.0.0.1 only, answers only a Host of 127.0.0.1 or localhost on its port, turns away other sites' Origin, and runs nothing without a key it makes each time it starts. Its own pages carry the key; the API under `/api` needs it in the `x-assistant-key` header. It's also written to `key` in the assistant's folder, mode 0600, for the Raycast extension. The server stops after an hour unused (`whittle-assistant serve --idle MINUTES`).

`cli/` is the `whittle-assistant` command: a Mix project packed by [Ampoule](https://github.com/filipecabaco/ampoule) into one file, so nobody needs Elixir to run it. Its sandbox (`cli/ampoule.toml`) lets it listen only on 4749, and see only `~/.local/share/whittle-assistant`, `~/.whittle`, and the folder it starts in, read-only, so `view` and `check` can read a tree. It may start any program, since the large model's approved commands run through it. To work on it: `cd cli && mix test`, and `MIX_ENV=prod ampoule release` to pack it.

## The Mac app

`app/` is Whittle Assistant as a Mac app. It's a window made with [ex_tauri](https://github.com/filipecabaco/ex_tauri), and behind it runs the same server as `whittle-assistant serve`, packed by Ampoule. The window has a port of its own, and the server also listens on 4749 so Raycast and the command find it. If `whittle-assistant serve` already has 4749, the app keeps to its own port and leaves serve's key alone. Closing the window stops the server and unloads every model, as `whittle stop` does, whatever else was using them.

The sidebar is Liquid Glass on macOS 26 and the usual sidebar material before that, and controls take the accent colour picked in System Settings. The menu bar has the commands and their shortcuts, such as ⌘N for a new widget, ⌥⌘N for a new chat, ⌘K for the chat, ⌘E to edit the panel, ⌘R to refresh it and ⌘1 to ⌘9 for the panels.

When the app is installed, `whittle-assistant open` opens it. Otherwise, and with `--browser`, it opens the browser.

Each release has it, as `whittle-assistant-app-aarch64-darwin.zip`, and the installer puts it in `~/Applications`. CI packs its server for the Mac on Linux, and puts it in a window built earlier, since only a Mac can build that (`scripts/pack-app.exs`). It's signed ad hoc and not notarized. Installed by the script, which downloads it with curl, it opens as it is; downloaded in a browser, macOS stops it the first time: right-click it and choose Open.

To build it from a clone (`app/README.md` has more):

```sh
cd app
mise install && mise run setup   # Erlang, Elixir, Rust, Ampoule and the Tauri CLI
mise run dev                     # a window on port 4750, and 4749
mise run package                 # src-tauri/target/release/bundle/macos/Whittle Assistant.app, and a .dmg
```

## Raycast

`raycast/` is a Raycast extension, and a way into the assistant from the launcher. It's plain JavaScript that Raycast runs as it is, so it needs no Node, npm or compile step.

It has one command, **Ask Whittle**: the chat, in Raycast. The answer is drawn as the widget the assistant would show, and Return adds it to the first panel of Whittle Assistant. Rows can also be opened one by one (Show Rows), and you can copy the answer, reply, or show the assistant. If you pick a model or a file, the request goes straight to `whittle run`, since the chat takes neither; an answer about a file can't be added, as a widget can't keep the file.

Raycast draws no HTML, so `raycast/widget.js` draws the kit's components as an SVG, in the kit's colours. A component added to `cli/priv/kit/kit.js` needs drawing there too; the extension's check says when one is missing. Buttons and fields are left out.

When the assistant is running, the extension uses its API at 127.0.0.1:4749, with the key from `~/.local/share/whittle-assistant/key`. When it isn't, the extension runs `whittle-assistant chat --json`, `widget run NAME --json` or `widget pin --json` instead. The extension keeps the name `whittle`, so Raycast updates it in place.

To work on it, install it from a clone instead:

```sh
elixir install.exs
```

That checks the extension, checks that Whittle answers, then has Raycast import `raycast/` from the clone through its import-extension link. Run it again after changing anything. `elixir install.exs --dry-run` does the checks and prints the link without opening Raycast.

To check the extension alone (every command has its file, every component the kit shows is drawn, each file parses with `node --check` if Node is installed, and no file names a host other than 127.0.0.1, where the assistant listens):

```sh
elixir scripts/check-raycast.exs
```

## What it uses from Whittle

`whittle-assistant` uses `run --json` (with `--model`, `--file`, `--command`, `--target`, `--repo`, `--count` and `--yes`), `list --json`, and `run --why --json`, `{model, why, needs}`, to decide which model a message or a widget asks. Projects use `memory --json`, `memory forget`, and `_meta.whittle.effort` when a session opens. A chat's session is opened again with `session/load`, and its instructions are sent as `systemPrompt`, when Whittle offers those. The Scheduled page uses `jobs` with `--json`, and the Mac app listens to `jobs watch`. It uses `whittle acp` for the large model: a prompt that starts with `/large` goes to the large model. Its session lists the skills it finds, for the `/` menu, and a prompt that starts with `/NAME` uses that skill. The Whittle page also uses `check`, `stats`, `retro`, `rules`, `large`, `search`, `memory` and `add` with `--json`, `settings --rows --json`, and the commands its changes show.

The Raycast extension uses `run --json` (with `--model`, `--file`, `--command`, and `--yes` once someone agrees; a chain of models answers with `status` and `answer`, or asks with `step` and `shown`) and `list --json`. Whittle's README documents these as stable for apps. From the assistant it uses `whittle-assistant open`, `chat --json` and `widget run|pin`, and `/health`, `/api/chat`, `/api/widgets` and `/api/widgets/NAME/run`. `scripts/check-raycast.exs` makes sure it reaches only 127.0.0.1:4749, and starts only `whittle` and `whittle-assistant`.

## The website

`site/` builds into `docs/` with `elixir site/build.exs`; the Raycast command it describes is read from `raycast/package.json`. `docs/` isn't committed. The pictures in `site/assets/shots/` are the Mac app's own window, in light and dark (`widgets`, `filter` and `demo` are its page, with widgets a large model on a Mac designed; the tokens in `tokens` are made up), and an answer as `raycast/widget.js` draws it. `site/og-card.html` says how to make the social card. The site shares Whittle's design (Whittle's `DESIGN.md`).

## CI

`.github/workflows/ci.yml` checks the extension, tests `whittle-assistant`, builds the site and checks that `site/install.sh` parses, on every push and pull request. On `main` it packs `raycast/` as `whittle-raycast.tar.gz` and `cli/` with Ampoule as `whittle-assistant-aarch64-darwin`, and the Mac app as `whittle-assistant-app-aarch64-darwin.zip`, each with its SHA-256, releases them as `v0.1.N` (N is the run number), then publishes the site, with `install.sh`, to GitHub Pages. It all runs on Linux. Pages must be set to deploy from GitHub Actions in the repository's settings.
