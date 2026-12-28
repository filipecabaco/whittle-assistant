defmodule WhittleAssistant.Projects do
  @moduledoc """
  Projects: what a person is working on, kept in `projects.json` as `%{"id",
  "name", "brief", "folders", "tag"}`. Chats and panels can belong to one.

  A chat in a project starts with its brief and what's remembered of it, and
  the large model works in its first folder. What's remembered is Whittle's
  memory, which every agent on this Mac shares, under the project's `tag`. The
  tag comes from its first name and stays when it's renamed, so nothing that
  was remembered is lost.
  """

  alias WhittleAssistant.{History, Panel, Whittle}

  @most_brief 8_000
  # How much of what's remembered a chat starts with. The model can search the rest.
  @most_memory 6_000
  @saving "When this settles a decision, finishes something or turns up a fact later chats will need, save it with memory_save before you answer, one thing at a time, so it makes sense on its own. Don't save what's here already, what only matters to this question, or a token or password: name it instead, such as GITHUB_TOKEN. When something here is out of date, save it again with its id."

  @keeping "The brief is what every chat here starts with: what the project is for, its plan and how they like things done. Keep it true. When this chat settles one of those, or something the brief says is out of date, change that part with the change_brief tool before you answer, briefly and in the brief's own style. Smaller things, such as one fact or one step done, go in memory. Never write that you've changed the brief unless the tool said so."
  # What tokens and keys look like, for what the model writes. Whittle hides the saved ones from it already.
  @token ~r/\b(gh[pousr]_|github_pat_|glpat-|sk[-_]|xox[abprs]-|AKIA|AIza|eyJ[\w-]{10,}\.)[\w-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY/

  defp file, do: Path.join(WhittleAssistant.home(), "projects.json")

  @doc "Every project, by name."
  def list, do: Enum.sort_by(all(), &String.downcase(&1["name"]))

  @doc "One project, or nil, also when `id` is nil."
  def get(id), do: id && Enum.find(all(), &(&1["id"] == id))

  @doc "A new project, with no folder and no brief yet."
  def add(name) do
    with {:ok, name} <- named(name) do
      locked(fn ->
        projects = all()
        tag = tag(name)
        id = Enum.find(Stream.concat([tag], Stream.map(2..999, &"#{tag}-#{&1}")), fn id -> !Enum.any?(projects, &(&1["id"] == id)) end)
        project = %{"id" => id, "name" => name, "brief" => "", "folders" => [], "tag" => tag}
        put!(projects ++ [project])
        {:ok, project}
      end)
    end
  end

  @doc """
  Changes any of its "name", "brief" and "folders". Folders are full paths, or start
  with ~, and have to be there. With "was", the brief as it was when it was opened, a
  brief a chat has changed meanwhile isn't written over.
  """
  def put(id, %{} = change) do
    locked(fn ->
      with %{} = project <- get(id) || gone(),
           :ok <- unchanged(change, project),
           {:ok, name} <- if(Map.has_key?(change, "name"), do: named(change["name"]), else: {:ok, project["name"]}),
           {:ok, brief} <- if(Map.has_key?(change, "brief"), do: brief(change["brief"]), else: {:ok, project["brief"]}),
           {:ok, folders} <- if(Map.has_key?(change, "folders"), do: folders(change["folders"], project), else: {:ok, project["folders"]}) do
        project = Map.merge(project, %{"name" => name, "brief" => brief, "folders" => folders})
        put!(Enum.map(all(), &if(&1["id"] == id, do: project, else: &1)))
        {:ok, project}
      end
    end)
  end

  @doc """
  Changes part of a project's brief, as the large model does: `old`, which has to
  be in it once, becomes `new`, or with no `old`, `new` goes at the end. Gives what
  changed, with the whole brief `"before"` and `"after"`.
  """
  def change_brief(id, old, new) do
    old = if is_binary(old), do: String.trim(old), else: ""

    locked(fn ->
      with %{"brief" => before} = project <- get(id) || gone(),
           true <- is_binary(new) || {:error, "Give the text, in new."},
           new = String.trim(new),
           false <- new =~ @token && {:error, "That looks to have a token or password in it. Name it instead, such as GITHUB_TOKEN."},
           {:ok, text} <- changed(before, old, new),
           {:ok, text} <- brief(text),
           false <- text == before && {:error, "That changes nothing."} do
        put!(Enum.map(all(), &if(&1["id"] == id, do: %{&1 | "brief" => text}, else: &1)))
        {:ok, %{"project" => id, "name" => project["name"], "old" => old, "new" => new, "before" => before, "after" => text}}
      end
    end)
  end

  defp changed("", "", new), do: {:ok, new}
  defp changed(before, "", new), do: {:ok, if(new == "", do: before, else: before <> "\n\n" <> new)}

  defp changed(before, old, new) do
    case String.split(before, old) do
      [first, rest] -> {:ok, first <> new <> rest}
      [_] -> {:error, "The brief doesn't have that text, word for word. It says:\n#{before}"}
      parts -> {:error, "The brief has that text #{length(parts) - 1} times. Give more of what's around it."}
    end
  end

  @doc "Takes back a change `change_brief/3` made, unless the brief has changed since."
  def restore_brief(id, %{"before" => before, "after" => text}) do
    locked(fn ->
      case get(id) do
        nil ->
          gone()

        %{"brief" => ^text} = project ->
          put!(Enum.map(all(), &if(&1["id"] == id, do: %{&1 | "brief" => before}, else: &1)))
          {:ok, %{project | "brief" => before}}

        _ ->
          {:error, "The brief has changed since, so this can't be undone here. Change it on the project's page."}
      end
    end)
  end

  @doc "Removes a project. Its chats, panels, folders and what's remembered of it all stay."
  def remove(id) do
    with %{} = project <- get(id) || gone() do
      locked(fn -> put!(Enum.reject(all(), &(&1["id"] == id))) end)
      History.leave(id)
      Panel.leave(id)
      {:ok, project}
    end
  end

  defp gone, do: {:error, "That project is gone."}

  @doc "A project as its page shows it: with its chats, its panels, and what's remembered of it, or why that couldn't be read."
  def page(id) do
    with %{} = project <- get(id) || gone() do
      remembered =
        case memories(project) do
          {:ok, memories} -> %{"memories" => memories}
          {:error, why} -> %{"memories" => [], "why" => why}
        end

      missing = Enum.reject(project["folders"], &File.dir?/1)

      {:ok,
       Map.merge(remembered, %{
         "project" => project,
         "missing" => missing,
         "chats" => Enum.filter(History.list(), &(&1["project"] == id)),
         "panels" => Enum.filter(Panel.list(), &(&1["project"] == id))
       })}
    end
  end

  @doc "What's remembered of a project, by any agent on this Mac, the newest first."
  def memories(%{"tag" => tag}) do
    with {:ok, said} <- Whittle.run(["memory", "--json"]) do
      case said do
        %{"memories" => all} when is_list(all) -> {:ok, Enum.filter(all, &(tag in List.wrap(&1["efforts"])))}
        _ -> {:error, "Whittle didn't say what's remembered."}
      end
    end
  end

  @doc "Forgets one thing, for every agent on this Mac."
  def forget(id) do
    with {n, ""} when n > 0 <- Integer.parse(to_string(id)),
         {:ok, _} <- Whittle.text(["memory", "forget", to_string(n)]) do
      {:ok, %{}}
    else
      {:error, why} -> {:error, why}
      _ -> {:error, "That isn't something that's remembered."}
    end
  end

  @doc """
  Where a chat in project `id` works, as `WhittleAssistant.Large.ask/2` takes
  it: `{:ok, options}`, with none for no project, or why it can't, when a
  folder is gone.
  """
  def place(id) do
    case get(id) do
      nil ->
        {:ok, []}

      %{"folders" => folders, "tag" => tag} = project ->
        case Enum.find(folders, &(not File.dir?(&1))) do
          nil -> {:ok, [effort: tag] ++ if(folders == [], do: [], else: [folder: hd(folders), folders: tl(folders)])}
          folder -> {:error, "The folder #{folder} isn't there any more. Change it on the page of #{project["name"]}."}
        end
    end
  end

  @doc """
  What the large model is told of project `id` before anything else, and, with
  someone there (`save`), when to remember something. With `lent`, it has the
  project's own tools (`WhittleAssistant.Lent`), and is told when to change the brief.
  """
  def about(id, save \\ true, lent \\ false) do
    case get(id) do
      nil ->
        if save,
          do:
            "If they tell you something later chats will need, such as a decision or how they like things done, save it with memory_save before you answer. Never save a token or password. " <>
              "What other chats saved is there too: when they mention something that isn't in this one, look for it with memory_search.",
          else: ""

      project ->
        """
        This chat is part of their project "#{project["name"]}".
        #{works(project["folders"])}
        #{if project["brief"] != "", do: "Its brief, in their words:\n#{project["brief"]}\n"}
        #{remembered(project)}
        #{if save, do: "\n" <> @saving}
        #{if lent, do: "\n" <> @keeping}
        """
    end
  end

  defp works([]), do: "It has no folder."
  defp works([one]), do: "Its folder is #{one}. Commands run there."
  defp works([first | rest]), do: "Its folders are #{Enum.join([first | rest], ", ")}. Commands run in the first."

  defp remembered(project) do
    case memories(project) do
      {:error, _} -> "What's remembered of it couldn't be read. memory_recent may work."
      {:ok, []} -> "Nothing is remembered of it yet."
      {:ok, memories} -> "What's remembered of it, the newest first:\n" <> whole(memories)
    end
  end

  defp unchanged(%{"brief" => _, "was" => was}, %{"brief" => brief}) when was != brief,
    do: {:error, "A chat has changed the brief since you opened this page. Copy what you wrote, then reload the page to see it."}

  defp unchanged(_, _), do: :ok

  # As many as fit, each whole, and how many didn't.
  defp whole(memories) do
    {lines, _} =
      Enum.reduce_while(memories, {[], 0}, fn m, {lines, size} ->
        line = "- #{m["kind"]} ##{m["id"]}, #{String.slice(to_string(m["updated"]), 0, 10)}: #{m["text"]}"
        size = size + String.length(line)
        if size > @most_memory and lines != [], do: {:halt, {lines, size}}, else: {:cont, {[line | lines], size}}
      end)

    left = length(memories) - length(lines)
    more = if left > 0, do: ["(#{left} older not shown here: find them with memory_search.)"], else: []
    Enum.join(Enum.reverse(lines) ++ more, "\n")
  end

  @doc "Asks for a folder with the Mac's own window: its path, or nil if they changed their mind."
  def choose, do: Application.get_env(:whittle_assistant, :choose, &window/0).()

  defp window do
    lines = ["activate", ~s|POSIX path of (choose folder with prompt "Choose a folder for this project")|]

    case System.cmd("/usr/bin/osascript", Enum.flat_map(lines, &["-e", &1]), stderr_to_stdout: true) do
      {path, 0} ->
        {:ok, %{"folder" => path |> String.trim() |> String.trim_trailing("/")}}

      # -128 is Cancel.
      {said, _} ->
        if said =~ "-128", do: {:ok, %{"folder" => nil}}, else: {:error, "The window didn't open. Type the folder's path instead."}
    end
  end

  # ---- What it takes ----

  defp named(name) do
    name = name |> to_string() |> String.trim() |> String.replace(~r/\s+/, " ")

    cond do
      name == "" -> {:error, "Give the project a name."}
      String.length(name) > 60 -> {:error, "Keep a project's name to 60 characters."}
      true -> {:ok, name}
    end
  end

  defp brief(text) do
    text = text |> to_string() |> String.trim()
    long = String.length(text)

    if long > @most_brief,
      do: {:error, "The brief is #{long} characters. Keep it to #{@most_brief}, as every chat starts with it."},
      else: {:ok, text}
  end

  # One that was there already and is gone now can stay while another is changed.
  defp folders(list, project) when is_list(list) do
    folders = for(f <- list, is_binary(f), f = String.trim(f), f != "", do: Path.expand(f)) |> Enum.uniq()

    cond do
      Enum.any?(list, &(is_binary(&1) and not (String.trim(&1) =~ ~r{\A(/|~(/|\z)|\z)}))) ->
        {:error, "Give a folder's full path, such as ~/Documents/work."}

      length(folders) > 10 ->
        {:error, "A project can have up to 10 folders."}

      bad = Enum.find(folders, &(not File.dir?(&1) and &1 not in project["folders"])) ->
        {:error, "There's no folder at #{bad}."}

      true ->
        {:ok, folders}
    end
  end

  defp folders(_, _), do: {:error, "Give the folders as a list."}

  # As Whittle writes one, so what it's given is what it keeps.
  defp tag(name) do
    tag =
      name
      |> String.downcase()
      |> String.replace(~r/[^\p{L}\p{N}._-]+/u, "-")
      |> String.slice(0, 60)
      |> String.replace(~r/\A[^\p{L}\p{N}]+|[^\p{L}\p{N}]+\z/u, "")

    if tag == "", do: "project", else: tag
  end

  # ---- Kept ----

  defp all do
    with {:ok, body} <- File.read(file()),
         {:ok, %{"projects" => projects}} when is_list(projects) <- JSON.decode(body),
         do: projects,
         else: (_ -> [])
  end

  defp put!(projects), do: WhittleAssistant.write!(file(), JSON.encode!(%{"projects" => projects}))
  defp locked(fun), do: :global.trans({__MODULE__, self()}, fun, [node()])
end
