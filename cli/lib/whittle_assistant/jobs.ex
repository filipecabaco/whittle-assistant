defmodule WhittleAssistant.Jobs do
  @moduledoc """
  Scheduled jobs, as the Scheduled page shows them. They're Whittle's own
  (`whittle jobs`), so what's set here is also in its TUI and its command, and
  goes on when the assistant is closed.

  Whittle says what a job would do before it's set, and the page shows that
  first. A job can belong to a project: then it reads the project's first folder.
  """

  alias WhittleAssistant.{Chat, Panel, Projects, Whittle}

  # How many runs the page lists. Each is read whole when it's opened.
  @runs 50
  # Whittle stops a job itself after half an hour.
  @longest 35 * 60_000

  @doc "The jobs, the next one first, and the latest runs, without what each said."
  def page do
    with {:ok, jobs} when is_list(jobs) <- Whittle.run(["jobs", "--json"]),
         {:ok, runs} when is_list(runs) <- Whittle.run(["jobs", "history", "--json"]) do
      {:ok,
       %{
         "jobs" => Enum.sort_by(jobs, &{&1["next"] == nil, &1["next"]}),
         "runs" => runs |> Enum.take(@runs) |> Enum.map(&brief/1),
         "more" => max(length(runs) - @runs, 0)
       }}
    else
      {:ok, _} -> {:error, "Whittle didn't say what's scheduled."}
      {:error, why} -> {:error, old(why)}
    end
  end

  defp brief(run), do: run |> Map.drop(["said"]) |> Map.update("refused", 0, &length(List.wrap(&1)))

  # What a Whittle from before jobs says.
  defp old(why) do
    if why =~ "no command called jobs",
      do: "This Whittle is too old to show what's scheduled. Update it: curl -fsSL https://filipecabaco.github.io/whittle/install.sh | sh",
      else: why
  end

  @doc "One run whole, by its id, or a job's latest."
  def run(id), do: with(:ok <- id?(id), do: Whittle.run(["jobs", "show", id, "--json"]))

  @doc """
  What a job would do, before it's set, or, with `yes`, sets it. `what` has
  `"when"` and `"what"`, and may have `"kind"` (remind, look or ask), `"folder"`
  and `"project"`. With an `"id"` it changes that one, in only what's given.
  """
  def set(what, yes \\ false)

  def set(%{"id" => id} = what, yes) do
    with :ok <- id?(id),
         {:ok, folder} <- folder(what) do
      parts = for key <- ["when", "what"], is_binary(what[key]), flag <- flag(key, String.trim(what[key])), do: flag
      Whittle.run(["jobs", "change", id, "--json"] ++ parts ++ flag("folder", folder) ++ if(yes, do: ["--yes"], else: []))
    end
  end

  def set(what, yes) do
    with {:ok, said} <- given(what["what"], "Say what to do."),
         {:ok, at} <- given(what["when"], "Say when, such as: every weekday at 9."),
         {:ok, folder} <- folder(what) do
      kind = if what["kind"] in ["remind", "look", "ask"], do: ["--" <> what["kind"]], else: []
      project = if Projects.get(what["project"]), do: flag("project", what["project"]), else: []
      agreed = if yes, do: ["--yes"], else: []
      # What's typed can't be read as a flag: it comes after `--`, or in its flag's own word.
      Whittle.run(["jobs", "add", "--json"] ++ agreed ++ kind ++ project ++ flag("folder", folder) ++ ["--", at, said])
    end
  end

  defp flag(_, nil), do: []
  defp flag(name, value), do: ["--#{name}=#{value}"]

  # A reminder reads nothing.
  defp folder(%{"kind" => "remind"}), do: {:ok, nil}
  defp folder(%{"folder" => folder}) when is_binary(folder), do: {:ok, String.trim(folder)}

  defp folder(%{"project" => id}) do
    with {:ok, place} <- Projects.place(id), do: {:ok, place[:folder]}
  end

  defp folder(_), do: {:ok, nil}

  @doc "Pauses a job, sets it going again, does it now or cancels it."
  def act(id, "now") do
    with :ok <- id?(id) do
      # It can take minutes. The page sees it running, and then how it went.
      Task.start(fn -> Whittle.text(["jobs", "run", id, "--json"], longest: @longest) end)
      {:ok, %{"said" => "Started."}}
    end
  end

  def act(id, act) when act in ["pause", "resume", "cancel"], do: with(:ok <- id?(id), do: Whittle.run(["jobs", act, id, "--json"]))
  def act(_, _), do: {:error, "A job can be paused, set going again, done now or cancelled."}

  @doc "Puts a widget on the first panel: the list of what's scheduled, or a box to set something in."
  def widget("list"), do: made("my scheduled jobs", model: "schedule", title: "Scheduled", look: "list", every: 300)

  # Tall enough for what it asks before it sets one.
  def widget("box") do
    with {:ok, made} <- made("remind me in 20 minutes to stretch", model: "schedule", as: "ask", title: "Remind me"),
         {:ok, _} <- Chat.resize(made["widget"], hd(Panel.list()), %{"columns" => 3, "rows" => 2}),
         do: {:ok, made}
  end

  def widget(_), do: {:error, "Say which: the list, or the box."}

  defp made(request, opts), do: Chat.make_on(request, hd(Panel.list()), opts)

  defp given(text, otherwise) do
    text = text |> to_string() |> String.trim()
    if text == "", do: {:error, otherwise}, else: {:ok, text}
  end

  defp id?(id), do: if(is_binary(id) and id =~ ~r/\A[a-z0-9]+(-\d+)?\z/, do: :ok, else: {:error, "There's no job called that."})
end
