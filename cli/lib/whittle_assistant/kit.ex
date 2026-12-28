defmodule WhittleAssistant.Kit do
  @moduledoc """
  The components widgets are built from, in the manner of shadcn/ui: cards,
  stats, tables, badges, tabs, inputs and the rest, drawn by `priv/kit/kit.js`.

  A widget's look is a tree of them, as data:

      %{"type" => "card", "props" => %{"title" => "Containers"}, "children" => [
        %{"type" => "stat", "props" => %{"label" => "Running", "value" => "{{result.view.rows.length}}"}},
        %{"type" => "result"}
      ]}

  A node is a string (text), a component (`type`, `props`, `children`), or a
  control node: `%{"each" => "result.view.rows", "as" => "row", "children" => [...]}`
  (with no `as`, each is both `item` and `row`)
  repeats its children, and `%{"if" => "result.answer", "children" => [...], "else" => [...]}`
  shows one or the other. Any string can hold `{{path}}`, read from what the page
  knows: `app`, `result` (Whittle's last answer, with each row's fields also as
  `row.field.NAME`) and `updated`. A string that is only `{{path}}` passes the
  value through, so a number stays a number.

  Trees are checked here before they're kept, and the page only ever puts text
  on the page, never HTML, so a tree can't run anything.
  """

  @tones ~w(default muted success warning danger)
  @variants ~w(default secondary outline ghost destructive)

  # What a component that shows rows takes besides them. All of it works on the page, on the rows already there.
  @rows %{
    "search" => :boolean,
    "filters" => :filters,
    "sort" => :sort,
    "page" => {:enum, [10, 25, 50, 100]},
    "details" => :boolean,
    "empty" => :string
  }
  @with_rows ~w(table list kanban timeline)

  @components %{
    "stack" => %{
      about: "Lays its children out in a column, or a row.",
      props: %{
        "direction" => {:enum, ~w(column row)},
        "gap" => {:enum, ~w(none sm md lg)},
        "align" => {:enum, ~w(start center end stretch)},
        "wrap" => :boolean
      },
      children: true,
      example: %{
        "type" => "stack",
        "props" => %{"direction" => "row", "gap" => "sm"},
        "children" => [%{"type" => "badge", "props" => %{"text" => "one"}}, %{"type" => "badge", "props" => %{"text" => "two"}}]
      }
    },
    "grid" => %{
      about: "Lays its children out in equal columns, fewer on a narrow window.",
      props: %{"columns" => {:enum, [1, 2, 3, 4]}, "gap" => {:enum, ~w(sm md lg)}},
      children: true,
      example: %{
        "type" => "grid",
        "props" => %{"columns" => 3},
        "children" => [
          %{"type" => "stat", "props" => %{"label" => "Running", "value" => 4}},
          %{"type" => "stat", "props" => %{"label" => "Stopped", "value" => 1, "tone" => "warning"}},
          %{"type" => "stat", "props" => %{"label" => "Failing", "value" => 0, "tone" => "success"}}
        ]
      }
    },
    "card" => %{
      about: "A raised box, with an optional title and description.",
      props: %{"title" => :string, "description" => :string},
      children: true,
      example: %{
        "type" => "card",
        "props" => %{"title" => "Containers", "description" => "On this Mac"},
        "children" => ["Whatever goes inside."]
      }
    },
    "separator" => %{about: "A thin line between things.", props: %{}, children: false, example: %{"type" => "separator"}},
    "tabs" => %{
      about: "Tabs; each child is a tab.",
      props: %{},
      children: true,
      example: %{
        "type" => "tabs",
        "children" => [
          %{"type" => "tab", "props" => %{"label" => "Answer"}, "children" => ["The answer."]},
          %{"type" => "tab", "props" => %{"label" => "Details"}, "children" => ["The details."]}
        ]
      }
    },
    "tab" => %{about: "One tab of tabs, with its label.", props: %{"label" => :string}, children: true, example: nil},
    "heading" => %{
      about: "A heading.",
      props: %{"text" => :string, "level" => {:enum, [1, 2, 3]}},
      children: false,
      example: %{"type" => "heading", "props" => %{"text" => "A heading", "level" => 2}}
    },
    "text" => %{
      about: "A line or paragraph of text.",
      props: %{
        "text" => :string,
        "tone" => {:enum, @tones},
        "size" => {:enum, ~w(sm md lg)},
        "mono" => :boolean,
        "weight" => {:enum, ~w(normal medium bold)}
      },
      children: false,
      example: %{"type" => "text", "props" => %{"text" => "Muted text, for what matters less.", "tone" => "muted"}}
    },
    "badge" => %{
      about: "A short label. Its tone follows the text (running, failed, pending) unless given.",
      props: %{"text" => :string, "tone" => {:enum, ["auto" | @tones]}, "variant" => {:enum, ~w(default secondary outline)}},
      children: false,
      example: %{
        "type" => "stack",
        "props" => %{"direction" => "row", "gap" => "sm"},
        "children" => [
          %{"type" => "badge", "props" => %{"text" => "running"}},
          %{"type" => "badge", "props" => %{"text" => "pending"}},
          %{"type" => "badge", "props" => %{"text" => "failed"}},
          %{"type" => "badge", "props" => %{"text" => "v0.1.3", "variant" => "outline"}}
        ]
      }
    },
    "alert" => %{
      about: "A message that stands out.",
      props: %{"title" => :string, "text" => :string, "tone" => {:enum, ~w(info success warning danger)}},
      children: false,
      example: %{
        "type" => "alert",
        "props" => %{"title" => "Read it first", "text" => "Small models get things wrong.", "tone" => "warning"}
      }
    },
    "code" => %{
      about: "Text as it is, in a fixed-width font, such as a command's output.",
      props: %{"text" => :string},
      children: false,
      example: %{"type" => "code", "props" => %{"text" => "NAMES     STATUS\nweb       Up 3 hours"}}
    },
    "copy" => %{
      about: "A line of text to take somewhere else, such as a command or an address, with a button that copies it.",
      props: %{"text" => :string, "label" => :string},
      children: false,
      example: %{"type" => "copy", "props" => %{"label" => "Install", "text" => "brew install jq"}}
    },
    "avatar" => %{
      about:
        "Someone's or something's name, with its initials in a circle. Nothing is fetched for it. In a table, a column with avatar: true shows these.",
      props: %{"name" => :string},
      children: false,
      example: %{"type" => "avatar", "props" => %{"name" => "Ada Lovelace"}}
    },
    "kbd" => %{
      about: "A key to press.",
      props: %{"text" => :string},
      children: false,
      example: %{"type" => "kbd", "props" => %{"text" => "⌘K"}}
    },
    "stat" => %{
      about:
        "A number that matters, with its label and an optional hint. `change` says how it moved, such as +12%, coloured only if `good` says which way is good. `trend` is a list of numbers, drawn as a small line.",
      props: %{
        "label" => :string,
        "value" => :any,
        "hint" => :string,
        "tone" => {:enum, @tones},
        "change" => :string,
        "good" => {:enum, ~w(up down)},
        "trend" => :any
      },
      children: false,
      example: %{
        "type" => "stat",
        "props" => %{
          "label" => "Open pull requests",
          "value" => 7,
          "hint" => "2 need review",
          "change" => "-3",
          "good" => "down",
          "trend" => [12, 11, 11, 9, 10, 8, 7]
        }
      }
    },
    "progress" => %{
      about: "A bar, from 0 to 1 (or a percentage such as \"42%\").",
      props: %{"value" => :any, "label" => :string, "tone" => {:enum, @tones}},
      children: false,
      example: %{"type" => "progress", "props" => %{"label" => "Disk", "value" => 0.62}}
    },
    "table" => %{
      about:
        "Rows as a table. `rows` is a list, usually {{result.view.rows}}; `columns` are {key, label, badge, avatar, hidden}: the key a path in a row, such as title or field.Status, the label its heading, and badge: true for a state.",
      props: Map.merge(@rows, %{"rows" => :any, "columns" => :list, "group" => :groups, "pick" => :boolean}),
      children: false,
      example: %{
        "type" => "table",
        "props" => %{
          "rows" => [
            %{"name" => "web", "image" => "acme/storefront", "status" => "Up 3 hours"},
            %{"name" => "db", "image" => "library/postgres", "status" => "Exited (1)"}
          ],
          "columns" => [
            %{"key" => "name", "label" => "Name"},
            %{"key" => "image", "label" => "Image"},
            %{"key" => "status", "label" => "Status", "badge" => true}
          ],
          "filters" => [
            %{"label" => "Only running", "key" => "status", "has" => "Up"},
            %{"label" => "Owner", "key" => "image", "before" => "/"},
            %{"label" => "Image", "key" => "image", "find" => true}
          ]
        }
      }
    },
    "list" => %{
      about: "Whittle's rows as a list: title, subtitle and tag, grouped when they have groups.",
      props: Map.merge(@rows, %{"rows" => :any, "group" => :groups}),
      children: false,
      example: %{
        "type" => "list",
        "props" => %{
          "rows" => [
            %{"title" => "nginx", "subtitle" => "1.27", "tag" => "running"},
            %{"title" => "postgres", "subtitle" => "17.2", "tag" => "running"},
            %{"title" => "redis", "subtitle" => "7.4", "tag" => "running"},
            %{"title" => "grafana", "subtitle" => "11.4", "tag" => "exited"},
            %{"title" => "prometheus", "subtitle" => "3.0", "tag" => "running"},
            %{"title" => "minio", "subtitle" => "2026", "tag" => "exited"},
            %{"title" => "mailpit", "subtitle" => "1.21", "tag" => "paused"},
            %{"title" => "registry", "subtitle" => "2.8", "tag" => "running"}
          ],
          "search" => true,
          "filters" => [%{"label" => "State", "key" => "tag"}]
        }
      }
    },
    "fields" => %{
      about: "Names and values, two columns. `items` is a list of [name, value].",
      props: %{"items" => :any},
      children: false,
      example: %{"type" => "fields", "props" => %{"items" => [["Model", "docker"], ["Ran", "docker ps"]]}}
    },
    "empty" => %{
      about: "What to show when there's nothing yet.",
      props: %{"title" => :string, "text" => :string},
      children: false,
      example: %{"type" => "empty", "props" => %{"title" => "Nothing yet", "text" => "Ask something above."}}
    },
    "skeleton" => %{
      about: "Grey lines while something loads.",
      props: %{"lines" => {:enum, [1, 2, 3, 4, 5]}},
      children: false,
      example: %{"type" => "skeleton", "props" => %{"lines" => 3}}
    },
    "input" => %{
      about: "A one-line field. Its name says what it is: input (the request) or text (text for the model to read). Return runs the app.",
      props: %{"name" => {:enum, ~w(input text)}, "label" => :string, "placeholder" => :string, "value" => :string},
      children: false,
      example: %{"type" => "input", "props" => %{"name" => "input", "label" => "Request", "placeholder" => "3pm in tokyo in lisbon"}}
    },
    "textarea" => %{
      about: "A box for longer text, named input or text.",
      props: %{"name" => {:enum, ~w(input text)}, "label" => :string, "placeholder" => :string, "rows" => {:enum, [3, 4, 6, 8, 12]}},
      children: false,
      example: %{"type" => "textarea", "props" => %{"name" => "text", "label" => "Text", "placeholder" => "Paste text here", "rows" => 3}}
    },
    "select" => %{
      about: "A choice from a list, named input or text. Options are [{value, label}].",
      props: %{"name" => {:enum, ~w(input text)}, "label" => :string, "options" => :list, "value" => :string},
      children: false,
      example: %{
        "type" => "select",
        "props" => %{
          "name" => "input",
          "label" => "City",
          "options" => [%{"value" => "time in tokyo", "label" => "Tokyo"}, %{"value" => "time in lisbon", "label" => "Lisbon"}]
        }
      }
    },
    "choice" => %{
      about:
        "A switch between a few requests to the widget's own model, for rows it doesn't have yet. Picking one asks the model again, so to narrow the rows already here use `filters` on the table instead. `options` are {label, request}, 2 to 8, the first being the widget's request. One to a widget.",
      props: %{"label" => :string, "options" => :requests},
      children: false,
      example: %{
        "type" => "choice",
        "props" => %{
          "label" => "Containers",
          "options" => [
            %{"label" => "Running", "request" => "which containers are running"},
            %{"label" => "All", "request" => "list all containers"}
          ]
        }
      }
    },
    "button" => %{
      about:
        "Runs the widget with what's in its fields (run), or runs it again as it is (refresh, drawn as an icon; label is its name and tooltip). It can't do anything to a row.",
      props: %{"label" => :string, "action" => {:enum, ~w(run refresh)}, "variant" => {:enum, @variants}},
      children: false,
      example: %{
        "type" => "stack",
        "props" => %{"direction" => "row", "gap" => "sm", "wrap" => true},
        "children" => [
          %{"type" => "button", "props" => %{"label" => "Run", "action" => "run"}},
          %{"type" => "button", "props" => %{"label" => "Secondary", "action" => "run", "variant" => "secondary"}},
          %{"type" => "button", "props" => %{"label" => "Outline", "action" => "run", "variant" => "outline"}},
          %{"type" => "button", "props" => %{"label" => "Ghost", "action" => "run", "variant" => "ghost"}}
        ]
      }
    },
    "chart" => %{
      about:
        "Numbers as a chart, one series. `data` is a list of numbers, [label, number] pairs, or rows (then `value` and `label` name a path in each, such as tag and title). To count rows instead, `by` names the path to count by.",
      props: %{
        "data" => :any,
        "by" => :string,
        "kind" => {:enum, ~w(bar line area spark rank)},
        "value" => :string,
        "label" => :string,
        "title" => :string,
        "unit" => :string
      },
      children: false,
      example: %{
        "type" => "chart",
        "props" => %{
          "kind" => "rank",
          "title" => "Disk used by folder",
          "unit" => " GB",
          "data" => [["Models", 42], ["Caches", 18], ["Projects", 9]]
        }
      }
    },
    "parts" => %{
      about:
        "What a whole is made of: one bar split in up to five parts, then Other, with each part's name, number and share. `data`, `value`, `label` and `by` are as for chart. Use it instead of a pie.",
      props: %{
        "data" => :any,
        "by" => :string,
        "value" => :string,
        "label" => :string,
        "title" => :string,
        "unit" => :string
      },
      children: false,
      example: %{
        "type" => "parts",
        "props" => %{"title" => "Storage", "unit" => " GB", "data" => [["Apps", 120], ["Photos", 80], ["Models", 42], ["System", 30]]}
      }
    },
    "heatmap" => %{
      about:
        "A square for each day, darker for more, for up to the last 26 weeks. `data` is [\"2026-12-01\", number] pairs, or rows (then `value` and `label` name a path in each), or `by` names the path of a date to count rows by.",
      props: %{
        "data" => :any,
        "by" => :string,
        "value" => :string,
        "label" => :string,
        "title" => :string,
        "unit" => :string
      },
      children: false,
      example: %{
        "type" => "heatmap",
        "props" => %{
          "title" => "Commits",
          "data" => [
            ["2026-11-16", 1],
            ["2026-11-18", 4],
            ["2026-11-24", 2],
            ["2026-12-01", 7],
            ["2026-12-02", 3],
            ["2026-12-10", 5],
            ["2026-12-14", 9]
          ]
        }
      }
    },
    "timeline" => %{
      about:
        "What happened, or will, and when, in the order given. `items` are {time, title, detail, tag}, or Whittle's rows. For steps with a state, use steps.",
      props: Map.put(@rows, "items", :any),
      children: false,
      example: %{
        "type" => "timeline",
        "props" => %{
          "items" => [
            %{"time" => "09:30", "title" => "Stand-up", "detail" => "15 min"},
            %{"time" => "11:00", "title" => "Release", "detail" => "v0.1.123", "tag" => "running"},
            %{"time" => "16:00", "title" => "Review", "tag" => "pending"}
          ]
        }
      }
    },
    "kanban" => %{
      about:
        "Rows in columns by their state. `rows` is a list, usually {{result.view.rows}}; `by` is the path to group by (tag unless said). A card shows title and subtitle.",
      props: Map.merge(@rows, %{"rows" => :any, "by" => :string}),
      children: false,
      example: %{
        "type" => "kanban",
        "props" => %{
          "rows" => [
            %{"title" => "Fix the login page", "subtitle" => "WEB-12", "tag" => "Todo"},
            %{"title" => "Faster search", "subtitle" => "WEB-9", "tag" => "In progress"},
            %{"title" => "New icons", "subtitle" => "WEB-7", "tag" => "In progress"},
            %{"title" => "Dark theme", "subtitle" => "WEB-3", "tag" => "Done"}
          ]
        }
      }
    },
    "tags" => %{
      about: "A few short words in a row, wrapping. `items` are words, or rows, whose titles show.",
      props: %{"items" => :any, "tone" => {:enum, ["auto" | @tones]}, "empty" => :string},
      children: false,
      example: %{"type" => "tags", "props" => %{"items" => ["elixir", "swift", "docker"], "tone" => "default"}}
    },
    "clock" => %{
      about: "The time now, kept up to date. `zone` is a name such as Asia/Tokyo; without one, it's this Mac's.",
      props: %{"zone" => :string, "label" => :string},
      children: false,
      example: %{"type" => "clock", "props" => %{"zone" => "Asia/Tokyo", "label" => "Tokyo"}}
    },
    "countdown" => %{
      about: "How long until a time, kept up to date. `to` is a date or time such as 2027-01-01 or 2027-01-01T09:00.",
      props: %{"to" => :string, "label" => :string},
      children: false,
      example: %{"type" => "countdown", "props" => %{"to" => "2027-01-01", "label" => "New year"}}
    },
    "gauge" => %{
      about: "A half circle from 0 to 1 (or a percentage), for how full something is.",
      props: %{"value" => :any, "label" => :string, "tone" => {:enum, @tones}},
      children: false,
      example: %{"type" => "gauge", "props" => %{"value" => "72%", "label" => "Battery", "tone" => "success"}}
    },
    "steps" => %{
      about: "Things in order, such as a timeline. `items` are {title, detail, state}; state is done, now, next or failed.",
      props: %{"items" => :any},
      children: false,
      example: %{
        "type" => "steps",
        "props" => %{
          "items" => [
            %{"title" => "Build", "state" => "done", "detail" => "2 min"},
            %{"title" => "Test", "state" => "now"},
            %{"title" => "Release", "state" => "next"}
          ]
        }
      }
    },
    "checklist" => %{
      about: "Things ticked or not. `items` are {text, done}. Ticking isn't saved.",
      props: %{"items" => :any},
      children: false,
      example: %{
        "type" => "checklist",
        "props" => %{"items" => [%{"text" => "Charger", "done" => true}, %{"text" => "Passport", "done" => false}]}
      }
    },
    "accordion" => %{
      about: "A part that opens and closes, with its title.",
      props: %{"title" => :string, "open" => :boolean},
      children: true,
      example: %{"type" => "accordion", "props" => %{"title" => "Details"}, "children" => ["Hidden until opened."]}
    },
    "markdown" => %{
      about: "Markdown: headings, lists, tables, quotes, bold, italic, code and links, which open in the browser.",
      props: %{"text" => :string},
      children: false,
      example: %{"type" => "markdown", "props" => %{"text" => "## Today\n- **Two** pull requests\n- `mix test` passes"}}
    },
    "json" => %{
      about: "Data as a tree that opens and closes.",
      props: %{"value" => :any},
      children: false,
      example: %{"type" => "json", "props" => %{"value" => %{"name" => "web", "ports" => [80, 443], "up" => true}}}
    },
    "diff" => %{
      about: "A unified diff, added and removed lines marked.",
      props: %{"text" => :string},
      children: false,
      example: %{"type" => "diff", "props" => %{"text" => "@@ -1,2 +1,2 @@\n name: web\n-image: nginx:1.26\n+image: nginx:1.27"}}
    },
    "tree" => %{
      about: "Files and folders, from a list of paths.",
      props: %{"paths" => :any},
      children: false,
      example: %{"type" => "tree", "props" => %{"paths" => ["lib/app.ex", "lib/app/server.ex", "test/app_test.exs", "mix.exs"]}}
    },
    "result" => %{
      about:
        "Whittle's last answer, drawn as it comes: rows as a list, output or an answer as text, a choice to make, or a change to agree to. Every app has one, so a change is never run without someone seeing it.",
      props: %{"empty" => :string},
      children: false,
      example: %{"type" => "result"}
    },
    "updated" => %{about: "When it last ran.", props: %{}, children: false, example: %{"type" => "updated"}},
    "theme" => %{
      about: "The System, Light and Dark switch. Every page has one at the top.",
      props: %{},
      children: false,
      example: %{"type" => "theme"}
    }
  }

  @nodes 400
  @depth 24
  @string 4_000

  @doc "The catalog, as `whittle-assistant widget components --json` prints it."
  def catalog do
    for {name, c} <- Enum.sort(@components) do
      %{
        "name" => name,
        "about" => c.about,
        "children" => c.children,
        "props" => Map.new(c.props, fn {prop, type} -> {prop, describe(type)} end),
        "example" => c.example,
        "examples" => for({about, view} <- examples(name), do: %{"about" => about, "view" => view})
      }
    end
  end

  # Changes people ask for, and the props that make them. Each is an example in the gallery, and the large model is
  # given them when it changes a widget, so a new kind of filter needs one here.
  @asks [
    {"hide the drafts unless I ask for them", %{"filters" => [%{"label" => "Hide drafts", "key" => "tag", "not" => "Draft", "on" => true}]},
     @with_rows},
    {"let me pick several repositories", %{"filters" => [%{"label" => "Repository", "key" => "field.Repository", "many" => true}]},
     @with_rows},
    {"fuzzy match on the repository", %{"filters" => [%{"label" => "Repository", "key" => "field.Repository", "find" => true}]},
     @with_rows},
    {"filter by organization, when rows have only owner/name",
     %{"filters" => [%{"label" => "Organization", "key" => "field.Repository", "before" => "/"}]}, @with_rows},
    {"only what changed in the last 7 days, and let me choose the dates",
     %{
       "filters" => [
         %{"label" => "Last 7 days", "key" => "date", "last" => 7},
         %{"label" => "Updated", "key" => "date", "range" => true}
       ]
     }, @with_rows},
    {"a switch for the big ones, over 100 lines", %{"filters" => [%{"label" => "Over 100 lines", "key" => "field.Lines", "above" => 100}]},
     @with_rows},
    {"newest first", %{"sort" => %{"key" => "date", "down" => true}}, @with_rows},
    {"group by repository, or by state",
     %{"group" => [%{"label" => "Repository", "key" => "field.Repository", "on" => true}, %{"label" => "State", "key" => "tag"}]},
     ~w(table list)},
    {"let me choose the columns, and hide the lines to start with",
     %{
       "pick" => true,
       "columns" => [
         %{"key" => "title", "label" => "Title"},
         %{"key" => "field.Author", "label" => "Author", "avatar" => true},
         %{"key" => "tag", "label" => "State", "badge" => true},
         %{"key" => "field.Lines", "label" => "Lines", "hidden" => true}
       ]
     }, ~w(table)},
    {"25 at a time, with everything about one behind a button", %{"page" => 25, "details" => true}, @with_rows}
  ]

  # More of what a component can look like, beside its `example`.
  @more %{
    "stat" => [
      {"One that got worse", %{"label" => "Failed builds", "value" => 4, "change" => "+3", "good" => "down", "tone" => "danger"}},
      {"Only a number", %{"label" => "Running", "value" => 12}}
    ],
    "progress" => [{"Nearly full", %{"label" => "Memory", "value" => "93%", "tone" => "danger"}}],
    "gauge" => [{"Running low", %{"label" => "Battery", "value" => "11%", "tone" => "danger"}}],
    "alert" => [
      {"Something failed", %{"title" => "The build failed", "text" => "2 tests didn't pass.", "tone" => "danger"}},
      {"All is well", %{"title" => "Up to date", "tone" => "success"}}
    ],
    "chart" => [
      {"Over time, as a line",
       %{"kind" => "line", "title" => "Requests", "data" => [["Mon", 120], ["Tue", 180], ["Wed", 150], ["Thu", 240]]}},
      {"Over time, filled",
       %{"kind" => "area", "title" => "Memory", "unit" => " GB", "data" => [["9:00", 6], ["10:00", 9], ["11:00", 8], ["12:00", 12]]}},
      {"A few side by side", %{"kind" => "bar", "title" => "Commits", "data" => [["Mon", 3], ["Tue", 7], ["Wed", 2]]}},
      {"Small, with no labels", %{"kind" => "spark", "data" => [3, 5, 4, 8, 6, 9]}}
    ],
    "copy" => [{"An address", %{"text" => "http://127.0.0.1:4749"}}],
    "avatar" => [{"A user's name", %{"name" => "@octocat"}}]
  }

  # Made up, for `@asks` to be drawn with.
  defp sample("timeline"), do: %{"items" => sample()}

  defp sample("table") do
    columns = [
      %{"key" => "title", "label" => "Title"},
      %{"key" => "field.Repository", "label" => "Repository"},
      %{"key" => "tag", "label" => "State", "badge" => true},
      %{"key" => "date", "label" => "Updated"}
    ]

    %{"rows" => sample(), "columns" => columns}
  end

  defp sample(_), do: %{"rows" => sample()}

  defp sample do
    for {title, repository, author, state, date, lines} <- [
          {"Fix the login page", "acme/web", "Ada Lovelace", "Open", "2026-12-28", 42},
          {"Faster search", "acme/api", "Alan Turing", "Draft", "2026-12-27", 310},
          {"New icons", "acme/web", "Grace Hopper", "Open", "2026-12-20", 1200},
          {"Update the packages", "tools/cli", "Alan Turing", "Merged", "2026-11-30", 9}
        ] do
      fields = %{"Repository" => repository, "Author" => author, "Lines" => lines}
      %{"title" => title, "subtitle" => repository, "tag" => state, "date" => date, "field" => fields}
    end
  end

  # `{what it shows, a tree}`, besides a component's `example`. What rows can do is shown once, with a table.
  defp examples("table"),
    do: for({asked, props, _} <- @asks, do: {asked, %{"type" => "table", "props" => Map.merge(sample("table"), props)}})

  defp examples(name), do: for({about, props} <- @more[name] || [], do: {about, %{"type" => name, "props" => props}})

  @doc """
  What some changes took, for a model to change a widget by: those for the
  components in its tree, and the looks of the ones `asked` names.
  """
  def changes(types, asked) do
    rows = Enum.filter(types, &(&1 in @with_rows))

    changes =
      for {words, props, for} <- @asks,
          type = Enum.find(rows, &(&1 in for)),
          do: "- #{words}: #{JSON.encode!(%{"change" => type, "props" => props})}"

    looks =
      for {name, examples} <- @more,
          asked =~ ~r/\b#{name}s?\b/i,
          {about, props} <- examples,
          do: "- #{about}: #{JSON.encode!(%{"type" => name, "props" => props})}"

    Enum.join(changes ++ looks, "\n")
  end

  @doc "The kinds of component that show rows."
  def with_rows, do: @with_rows

  # What a reply in the chat can't hold: it has nothing to run, type in or switch.
  @interactive ~w(input textarea select choice button result updated theme)

  @doc "The components a reply in the chat may use."
  def display, do: @components |> Map.keys() |> Enum.reject(&(&1 in @interactive)) |> Enum.sort()

  @doc """
  The components in a few lines each, for a model to write a tree with: name,
  what it is, its props. `only:` limits it to some names.
  """
  def brief(opts \\ []) do
    only = opts[:only] || Map.keys(@components)

    for {name, c} <- Enum.sort(@components), name in only do
      props = Enum.map_join(Enum.sort(c.props), ", ", fn {prop, type} -> "#{prop}: #{brief_type(type)}" end)
      "- #{name}#{if c.children, do: " (children)"}: #{c.about}#{if props != "", do: " Props: #{props}."}"
    end
    |> Enum.join("\n")
  end

  @doc "Which component suits what, in a few lines, for a model choosing them."
  def choosing do
    """
    Which to use:
    - one or a few numbers: stat, in a grid. How full something is: gauge or progress.
    - numbers over time: chart line or area. Comparing things: chart rank. Parts of a whole: parts. Something per day: heatmap.
    - things with several facts each: table. Things moving through states: kanban. Events with a time: timeline.
    - prose: text or markdown. The time now, here or somewhere: clock. Time left until something: countdown. Both keep going by themselves, so never write the time out as text.
    A row with a `url` is opened from its title, in a table, list, kanban or timeline: keep `url` in the row, and give it no column. An address in text is a link too.
    A table, list, kanban or timeline that may be long takes `search: true`: a field that finds rows as someone types, shown from 8 rows. `filters` narrows them: {label, key, is|not|has: TEXT} is a switch, such as {"label": "Only failing", "key": "tag", "is": "failed"}. So are above|below: NUMBER (or a size, such as "1 GB") and last|next: DAYS, for dates. A switch with "on": true starts on. And {label, key} alone is a menu of all the rows have there, with one to show them all, so give one menu and not a switch for each value. {label, key, "find": true} is a field to type in instead, for that one path, where close spellings count: use it when there are many values, or for fuzzy matching. {label, key, "many": true} picks several values, with how many rows have each. {label, key, "range": true} is a from and a to, for numbers or dates. Any of them can go by a part of the value, with `before` or `after` and the text it's split at: {"label": "Owner", "key": "field.Repository", "before": "/"} is a menu of owners, from owner/name. There may be 12; from the fifth on, those after the third go in a box, so put the ones used most first.
    They also take `sort`, the order to start in: {"key": "date", "down": true} is newest first; a table's headings sort it when pressed, so it needs nothing for that. `page` is how many rows show at a time, and `details: true` puts a button on each row for all its fields. A table or list takes `group`, a menu of what to group by: [{label, key, "on": true}], with on for the one it starts with. A table with `pick: true` lets someone choose its columns, and a column with `hidden: true` starts out of sight.
    All of these are props of that component and work at once on the rows already here, so use them for anything the rows can say: only some, hide some, pick one.
    Put the answer first and the detail after it, in tabs or an accordion if it's long. Use as few parts as show it, one card at most, and no card inside a card.\
    """
  end

  defp brief_type({:enum, values}), do: Enum.map_join(values, "|", &to_string/1)
  defp brief_type(type) when type in [:filters, :requests, :groups], do: "list"
  defp brief_type(:sort), do: "{key, down}"
  defp brief_type(type), do: Atom.to_string(type)

  @doc "Checks a tree a reply in the chat brings: only `display/0` components, no `result` needed."
  def check_display(tree) do
    with :ok <- check(tree, result: false) do
      # Not `--`, which takes one of each away, so a second stat was turned down.
      case Enum.reject(used(List.wrap(tree)), &(&1 in display())) do
        [] -> :ok
        [type | _] -> {:error, "A reply can't hold a #{type}."}
      end
    end
  end

  defp used(nodes) when is_list(nodes), do: Enum.flat_map(nodes, &used/1)
  defp used(%{} = node), do: List.wrap(node["type"]) ++ used(List.wrap(node["children"])) ++ used(List.wrap(node["else"]))
  defp used(_), do: []

  defp describe({:enum, values}), do: %{"one of" => values}

  defp describe(:filters),
    do:
      "list of {label, key}, with one of is, not, has, above, below, last, next, find: true, many: true or range: true; on: true for a switch that starts on; and before or after to go by a part of the value"

  defp describe(:groups),
    do: "list of {label, key}, with before or after to go by a part of the value, and on: true for the one it starts with"

  defp describe(:sort), do: "{key, down: true for the highest first}"

  defp describe(:requests), do: "list of {label, request}"
  defp describe(type), do: Atom.to_string(type)

  @doc "The requests a tree lets someone choose between, the only ones a board may be asked instead of its own."
  def requests(nodes) when is_list(nodes), do: Enum.flat_map(nodes, &requests/1)
  def requests(%{"type" => "choice", "props" => %{"options" => options}}), do: for(%{"request" => request} <- options, do: request)
  def requests(%{} = node), do: requests(List.wrap(node["children"]) ++ List.wrap(node["else"]))
  def requests(_), do: []

  @doc "The look each block starts with, which an app may replace with its own tree."
  def view("board", _app) do
    [
      %{
        "type" => "stack",
        "props" => %{"direction" => "row", "gap" => "sm", "align" => "center"},
        "children" => [
          %{"type" => "button", "props" => %{"label" => "Run again", "action" => "refresh", "variant" => "outline"}},
          %{"type" => "updated"}
        ]
      },
      %{"type" => "result"}
    ]
  end

  def view("answer", app) do
    often =
      if app["feed"] && app["every"],
        do: [%{"type" => "badge", "props" => %{"text" => WhittleAssistant.Design.every(app["every"]), "variant" => "outline"}}],
        else: []

    [
      %{
        "type" => "stack",
        "props" => %{"direction" => "row", "gap" => "sm", "align" => "center"},
        "children" => [
          %{
            "type" => "button",
            "props" => %{"label" => if(app["feed"], do: "Run again", else: "Ask again"), "action" => "refresh", "variant" => "outline"}
          },
          %{"type" => "updated"}
          | often
        ]
      },
      %{"type" => "result"}
    ]
  end

  def view("ask", app) do
    [
      %{
        "type" => "stack",
        "props" => %{"direction" => "row", "gap" => "sm"},
        "children" => [
          %{"type" => "input", "props" => %{"name" => "input", "placeholder" => placeholder(app)}},
          %{"type" => "button", "props" => %{"label" => "Ask", "action" => "run"}}
        ]
      },
      %{"type" => "result", "props" => %{"empty" => "Ask something above."}}
    ]
  end

  def view("paste", app) do
    [
      %{"type" => "textarea", "props" => %{"name" => "text", "placeholder" => "Paste text here", "rows" => 8}},
      %{
        "type" => "stack",
        "props" => %{"direction" => "row", "gap" => "sm"},
        "children" => [
          %{"type" => "input", "props" => %{"name" => "input", "value" => app["request"]}},
          %{"type" => "button", "props" => %{"label" => "Run", "action" => "run"}}
        ]
      },
      %{"type" => "result", "props" => %{"empty" => "Paste some text, then run it."}}
    ]
  end

  defp placeholder(%{"model" => "timezone"}), do: "3pm in tokyo in lisbon"
  defp placeholder(app), do: app["request"]

  @doc """
  Checks a tree (a node or a list of them): `:ok`, or `{:error, why}` naming
  where. It must have a `result`, so a change is always shown before it runs.
  """
  def check(tree, opts \\ []) do
    nodes = List.wrap(tree)

    with :ok <- walk(nodes, "view", 0),
         :ok <- within(count(nodes)),
         :ok <- one_choice(nodes),
         do: if(Keyword.get(opts, :result, true), do: has_result(nodes), else: :ok)
  end

  defp one_choice(nodes) do
    if Enum.count(used(nodes), &(&1 == "choice")) > 1,
      do: {:error, "The view has more than one choice; a widget asks one request at a time."},
      else: :ok
  end

  defp within(n) when n > @nodes, do: {:error, "The view has #{n} parts; keep it under #{@nodes}."}
  defp within(_), do: :ok

  defp has_result(nodes) do
    if Enum.any?(nodes, &result?/1),
      do: :ok,
      else: {:error, ~s(The view needs a {"type": "result"}, where Whittle's answers, choices and changes to agree to are shown.)}
  end

  defp result?(%{"type" => "result"}), do: true
  defp result?(%{} = node), do: Enum.any?(List.wrap(node["children"]) ++ List.wrap(node["else"]), &result?/1)
  defp result?(_), do: false

  defp count(nodes), do: Enum.reduce(nodes, 0, fn node, n -> n + 1 + count(inside(node, "children")) + count(inside(node, "else")) end)

  defp inside(%{} = node, key) when is_list(:erlang.map_get(key, node)), do: node[key]
  defp inside(_, _), do: []

  defp walk(_, at, depth) when depth > @depth, do: {:error, "#{at} is nested too deep."}

  defp walk(nodes, at, depth) when is_list(nodes) do
    nodes |> Enum.with_index() |> Enum.reduce_while(:ok, fn {node, i}, :ok -> halt(part(node, "#{at}[#{i}]", depth)) end)
  end

  defp walk(_, at, _), do: {:error, "#{at} should be a list of parts."}

  defp halt(:ok), do: {:cont, :ok}
  defp halt(error), do: {:halt, error}

  defp part(text, at, _) when is_binary(text), do: string(text, at)

  defp part(%{"each" => path} = node, at, depth) do
    with :ok <- only(node, ~w(each as index children), at),
         :ok <- path(path, "#{at}.each"),
         :ok <- name(node["as"] || "item", "#{at}.as"),
         :ok <- name(node["index"] || "i", "#{at}.index") do
      walk(node["children"] || [], "#{at}.children", depth + 1)
    end
  end

  defp part(%{"if" => path} = node, at, depth) do
    with :ok <- only(node, ~w(if children else), at),
         :ok <- path(path, "#{at}.if"),
         :ok <- walk(node["children"] || [], "#{at}.children", depth + 1) do
      walk(node["else"] || [], "#{at}.else", depth + 1)
    end
  end

  defp part(%{"type" => type} = node, at, depth) when is_map_key(@components, type) do
    c = @components[type]
    props = node["props"] || %{}

    cond do
      (error = only(node, ~w(type props children), at)) != :ok -> error
      not is_map(props) -> {:error, "#{at}.props should be an object."}
      not c.children and node["children"] not in [nil, []] -> {:error, "#{at}: a #{type} has no children."}
      true -> with :ok <- props(props, c.props, "#{at} (#{type})"), do: walk(node["children"] || [], "#{at}.children", depth + 1)
    end
  end

  defp part(%{"type" => type}, at, _),
    do: {:error, "#{at}: there's no component called #{inspect(type)}. See them all: whittle-assistant widget components"}

  defp part(_, at, _), do: {:error, "#{at} should be text, a component with a type, or an each or if."}

  defp only(node, keys, at) do
    case Map.keys(node) -- keys do
      [] -> :ok
      extra -> {:error, "#{at} has #{Enum.join(extra, ", ")}, which it doesn't take."}
    end
  end

  defp props(props, allowed, at) do
    Enum.reduce_while(props, :ok, fn {prop, value}, :ok ->
      case allowed do
        %{^prop => type} -> halt(value(value, type, "#{at}.#{prop}"))
        _ -> {:halt, {:error, "#{at} has no prop #{prop}. It takes: #{allowed |> Map.keys() |> Enum.sort() |> Enum.join(", ")}"}}
      end
    end)
  end

  # What can be asked is read here, so it can't come from an answer.
  defp value(list, :requests, at) when is_list(list) and length(list) in 2..8, do: each(list, at, &asks/2)
  defp value(_, :requests, at), do: {:error, "#{at} should be a list of 2 to 8 {label, request}."}

  defp value(list, :filters, at) when is_list(list) and length(list) <= 12,
    do: with(:ok <- each(list, at, &filter/2), do: labels(list, at))

  defp value(_, :filters, at), do: {:error, "#{at} should be a list of up to 12 {label, key}."}

  defp value(list, :groups, at) when is_list(list) and length(list) <= 6, do: each(list, at, &group/2)
  defp value(_, :groups, at), do: {:error, "#{at} should be a list of up to 6 {label, key}."}

  defp value(%{"key" => key} = sort, :sort, at) do
    with :ok <- only(sort, ~w(key down), at), :ok <- key(key, "#{at}.key"), do: value(sort["down"] || false, :boolean, "#{at}.down")
  end

  defp value(_, :sort, at), do: {:error, "#{at} should be {key, down}."}
  # A binding stands for any type; the page reads it when it draws.
  defp value("{{" <> _ = text, _, at), do: string(text, at)
  defp value(text, :string, at) when is_binary(text), do: string(text, at)
  defp value(n, :string, _) when is_number(n), do: :ok
  defp value(b, :boolean, _) when is_boolean(b), do: :ok
  defp value(list, :list, at) when is_list(list), do: data(list, at)
  defp value(any, :any, at), do: data(any, at)

  defp value(v, {:enum, values}, at),
    do: if(v in values, do: :ok, else: {:error, "#{at} is #{inspect(v)}; it's one of: #{Enum.map_join(values, ", ", &inspect/1)}"})

  defp value(v, type, at), do: {:error, "#{at} is #{inspect(v)}, which isn't a #{type}."}

  defp each(list, at, check) do
    list |> Enum.with_index() |> Enum.reduce_while(:ok, fn {item, i}, :ok -> halt(check.(item, "#{at}[#{i}]")) end)
  end

  defp asks(%{"label" => label, "request" => request} = option, at) do
    with :ok <- only(option, ~w(label request), at), :ok <- said(label, "#{at}.label"), do: said(request, "#{at}.request")
  end

  defp asks(_, at), do: {:error, "#{at} should be {label, request}."}

  @typed ~w(find many range)
  @switches ~w(is not has above below last next)

  defp filter(%{"label" => label, "key" => key} = filter, at) do
    with :ok <- only(filter, ~w(label key on before after) ++ @typed ++ @switches, at),
         :ok <- named(label, key, filter, at),
         :ok <- kind(Map.take(filter, @typed ++ @switches) |> Map.to_list(), at) do
      case filter do
        %{"on" => on} when not is_boolean(on) ->
          {:error, "#{at}.on should be true or false."}

        %{"on" => _} ->
          if Enum.any?(@switches, &filter[&1]),
            do: :ok,
            else: {:error, "#{at}.on is only for a switch, with one of #{Enum.join(@switches, ", ")}."}

        _ ->
          :ok
      end
    end
  end

  defp filter(_, at), do: {:error, "#{at} should have a label and a key."}

  defp kind([], _), do: :ok
  defp kind([{kind, true}], _) when kind in @typed, do: :ok
  defp kind([{kind, _}], at) when kind in @typed, do: {:error, "#{at}.#{kind} can only be true: what it's for is chosen on the page."}
  defp kind([{kind, text}], at) when kind in ~w(is not has), do: said(text, "#{at}.#{kind}")
  defp kind([{kind, days}], _) when kind in ~w(last next) and days in 0..3650, do: :ok
  defp kind([{kind, _}], at) when kind in ~w(last next), do: {:error, "#{at}.#{kind} should be a number of days."}
  defp kind([{"above", from}, {"below", to}], at), do: with(:ok <- kind([{"above", from}], at), do: kind([{"below", to}], at))

  defp kind([{kind, n}], at) when kind in ~w(above below),
    do: if(quantity(n), do: :ok, else: {:error, "#{at}.#{kind} should be a number, or a size such as 1 GB."})

  defp kind(_, at), do: {:error, "#{at} takes one of #{Enum.join(@switches ++ @typed, ", ")}, or above and below together."}

  @doc "A number, or text that's one with what's often around it, such as $1,200, 42% or 1.5 GB, as the page reads it; nil for the rest."
  def quantity(n) when is_number(n), do: n

  def quantity(text) when is_binary(text) do
    with [_, number | unit] <- Regex.run(~r/^\s*[$€£]?\s*(-?[\d,]*\.?\d+)\s*(%|[KMGT]?i?B)?\s*$/iu, text),
         number = number |> String.replace(",", "") |> String.replace(~r/^(-?)\./, "\\g{1}0."),
         {n, ""} <- Float.parse(number),
         do: n * Integer.pow(1000, size(unit)),
         else: (_ -> nil)
  end

  def quantity(_), do: nil

  defp size([unit]) when unit != "%", do: Enum.find_index(~w(B K M G T), &(&1 == String.upcase(String.first(unit))))
  defp size(_), do: 0

  defp group(%{"label" => label, "key" => key} = group, at) do
    with :ok <- only(group, ~w(label key on before after), at),
         :ok <- named(label, key, group, at),
         do: value(group["on"] || false, :boolean, "#{at}.on")
  end

  defp group(_, at), do: {:error, "#{at} should have a label and a key."}

  defp named(label, key, node, at) do
    with :ok <- said(label, "#{at}.label"),
         :ok <- key(key, "#{at}.key"),
         do: split(Map.take(node, ~w(before after)) |> Map.to_list(), at)
  end

  # The page keeps each control by its label, so one that's typed in can't share its label. Others that do aren't refused:
  # a widget saved with them would lose its look, as saved ones are checked too.
  defp labels(filters, at) do
    typed = for f <- filters, Enum.any?(~w(find many range on above below last next), &f[&1]), do: f["label"]

    case Enum.filter(typed, fn label -> Enum.count(filters, &(&1["label"] == label)) > 1 end) do
      [] -> :ok
      [label | _] -> {:error, "#{at} has two called #{inspect(label)}; give each its own label."}
    end
  end

  # The text a value is split at may be a space, which `said` wouldn't take.
  defp split([], _), do: :ok
  defp split([{_, text}], _) when is_binary(text) and text != "" and byte_size(text) <= 20, do: :ok
  defp split([{side, _}], at), do: {:error, "#{at}.#{side} should be the text a value is split at, such as /."}
  defp split(_, at), do: {:error, "#{at} takes one of before and after."}

  # A row's fields are named as its command names them, such as "Head branch".
  defp key("field." <> name = key, at) do
    if name =~ ~r/^[\p{L}\p{N}_][\p{L}\p{N}_ %#()\/-]{0,59}$/u, do: :ok, else: path(key, at)
  end

  defp key(key, at), do: path(key, at)

  defp said(text, at) when is_binary(text) do
    if String.trim(text) == "" or byte_size(text) > 500 or text =~ "{{", do: {:error, "#{at} should be a few plain words."}, else: :ok
  end

  defp said(_, at), do: {:error, "#{at} should be a few plain words."}

  # Plain data only, and not too much of it.
  defp data(text, at) when is_binary(text), do: string(text, at)
  defp data(v, _) when is_number(v) or is_boolean(v) or is_nil(v), do: :ok
  defp data(list, at) when is_list(list), do: list |> Enum.take(1_000) |> Enum.reduce_while(:ok, fn v, :ok -> halt(data(v, at)) end)
  defp data(%{} = map, at), do: map |> Map.values() |> Enum.reduce_while(:ok, fn v, :ok -> halt(data(v, at)) end)

  defp string(text, at) when byte_size(text) > @string, do: {:error, "#{at} is too long."}
  defp string(_, _), do: :ok

  defp path(path, at) when is_binary(path) do
    if path =~ ~r/^[A-Za-z_][A-Za-z0-9_]*(\[\d+\]|\.[A-Za-z0-9_-]+)*$/,
      do: :ok,
      else: {:error, "#{at} should be a path such as result.view.rows."}
  end

  defp path(_, at), do: {:error, "#{at} should be a path such as result.view.rows."}

  defp name(name, at) when is_binary(name),
    do: if(name =~ ~r/^[a-z][a-z0-9_]{0,20}$/, do: :ok, else: {:error, "#{at} should be a short lowercase name."})

  defp name(_, at), do: {:error, "#{at} should be a short lowercase name."}
end
