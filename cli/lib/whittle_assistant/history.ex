defmodule WhittleAssistant.History do
  @moduledoc """
  The chats, kept on this computer, readable only by this user: which there are
  in `chats.json`, and each one's turns in `chats/ID.json`. A turn is `%{"id",
  "at", "who" => "you" | "whittle", "reply", "widget", "files"}`: what was
  typed or the reply as the page draws it, the widget it was about, so each
  widget has a thread of its own across the chats, and what was attached. What
  the person was asked to allow on the way to the reply is kept with the
  question, in "steps". Turns are numbered across all the chats. Only the last
  #{200} turns of a chat are kept, and the last #{200} chats.

  A question is kept as it's asked and its reply when it comes, so a chat can
  be left and come back to meanwhile. `working/2` says which are being answered.

  Raycast's questions, which name no chat, go to one of their own. The single
  chat of earlier versions, `chat.json`, becomes the first.
  """

  alias WhittleAssistant.{Files, Projects, Refused, Stop}

  @keep 200
  @big 100_000
  @elsewhere "elsewhere"

  defp file, do: Path.join(WhittleAssistant.home(), "chats.json")
  defp file(id), do: Path.join([WhittleAssistant.home(), "chats", id <> ".json"])
  defp old, do: Path.join(WhittleAssistant.home(), "chat.json")

  # ---- The chats ----

  @doc "Every chat, the last used first: `%{\"id\", \"title\", \"at\", \"working\"}`, its `\"project\"` if it's in one, and the `\"queue\"` of what's waiting to be sent there."
  def list do
    index()["chats"]
    |> Enum.sort_by(& &1["at"], :desc)
    |> Enum.map(&Map.put(&1, "working", working?(&1["id"])))
  end

  def get(id), do: Enum.find(list(), &(&1["id"] == id))

  @doc "A new chat, named after what's asked first, in `project` if that's one's id."
  def create(text, project \\ nil), do: made(Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false), title(text), project)

  defp made(id, title, project \\ nil) do
    chat = %{"id" => id, "title" => title, "at" => now()}
    chat = if Projects.get(project), do: Map.put(chat, "project", project), else: chat

    locked(fn ->
      index = index()
      {kept, dropped} = [chat | index["chats"]] |> Enum.sort_by(& &1["at"], :desc) |> Enum.split(@keep)
      Enum.each(dropped, &forget(&1["id"]))
      put(%{index | "chats" => kept})
    end)

    Map.put(chat, "working", false)
  end

  defp title(text) do
    line = text |> to_string() |> String.trim() |> String.split("\n") |> hd() |> String.trim()

    cond do
      line == "" -> "New chat"
      String.length(line) > 60 -> String.trim(String.slice(line, 0, 59)) <> "…"
      true -> line
    end
  end

  def rename(id, title) do
    case title |> to_string() |> String.trim() do
      "" -> {:error, "Give it a name."}
      _ when id == nil -> {:error, "There's no chat called that."}
      title -> change(id, &Map.put(&1, "title", title(title)))
    end
  end

  @doc "Puts a chat in a project, or takes it out of the one it's in, with nil."
  def move(id, nil), do: change(id, &Map.delete(&1, "project"))

  def move(id, project),
    do: if(Projects.get(project), do: change(id, &Map.put(&1, "project", project)), else: {:error, "That project is gone."})

  @doc "Takes every chat out of a project that's gone."
  def leave(project) do
    locked(fn ->
      index = index()
      put(%{index | "chats" => Enum.map(index["chats"], &if(&1["project"] == project, do: Map.delete(&1, "project"), else: &1))})
    end)
  end

  @doc "Deletes a chat and what was attached in it."
  def remove(id) do
    cond do
      get(id) == nil ->
        {:error, "That chat is gone."}

      working?(id) ->
        {:error, "Whittle is still answering there. Delete it once it's done."}

      true ->
        locked(fn ->
          forget(id)
          index = index()
          put(%{index | "chats" => Enum.reject(index["chats"], &(&1["id"] == id))})
        end)

        {:ok, %{"chats" => list()}}
    end
  end

  @doc "Deletes every chat, and what was asked in them that no widget could do."
  def clear do
    Refused.clear()
    Enum.each(list(), &remove(&1["id"]))
  end

  defp forget(id) do
    waiting = Enum.find_value(index()["chats"], [], &(&1["id"] == id && &1["queue"])) || []
    Files.remove(files(turns(id)) ++ Enum.flat_map(waiting, & &1["files"]))
    File.rm(file(id))
  end

  defp change(id, fun) do
    locked(fn ->
      index = index()

      case Enum.find(index["chats"], &(&1["id"] == id)) do
        nil ->
          {:error, "That chat is gone."}

        chat ->
          new = fun.(chat)
          put(%{index | "chats" => Enum.map(index["chats"], &if(&1["id"] == id, do: new, else: &1))})
          {:ok, new}
      end
    end)
  end

  @doc "Changes what's waiting in chat `id` (`WhittleAssistant.Queue`): `fun` is given it, and gives `{said, what's left}`."
  def queue(id, fun) do
    locked(fn ->
      with %{} = chat <- Enum.find(index()["chats"], &(&1["id"] == id)) || {:error, "That chat is gone."} do
        waiting = chat["queue"] || []
        {said, left} = fun.(waiting)
        if left != waiting, do: change(id, &if(left == [], do: Map.delete(&1, "queue"), else: Map.put(&1, "queue", left)))
        said
      end
    end)
  end

  # ---- Who's being answered ----

  @doc """
  Runs `fun` as chat `id`'s answer, one at a time. It's known by the process
  that does it, so one that stops half way isn't waited for.
  """
  def working(id, fun) do
    # One process can answer many requests. A stop that came too late for the last one isn't for this.
    Stop.forget()

    case :global.register_name({__MODULE__, id}, self()) do
      :yes ->
        try do
          fun.()
        after
          :global.unregister_name({__MODULE__, id})
        end

      :no ->
        {:error, "Whittle is still answering in that chat."}
    end
  end

  def working?(id), do: :global.whereis_name({__MODULE__, id}) != :undefined

  @doc "Stops chat `id`'s answer. `how` is what comes next, as `WhittleAssistant.Stop.ask/2` takes it."
  def stop(id, how) do
    case :global.whereis_name({__MODULE__, id}) do
      :undefined ->
        {:error, "Nothing's being answered there."}

      pid ->
        Stop.ask(pid, how)
        {:ok, %{}}
    end
  end

  # ---- What was said ----

  @doc "Keeps what was asked in chat `id` (nil: the one for questions from elsewhere), and gives the chat's id."
  def ask(id, text, files \\ []) do
    id = id || elsewhere()
    Files.sent(files)
    add(id, [%{"who" => "you", "reply" => text, "widget" => about(text, nil), "files" => files}])
    id
  end

  @doc """
  Keeps what the person was asked to allow while chat `id` is being answered, and
  what they said (`:once`, `:always`, `:chat` or `:no`, or `:auto` for what auto mode did without
  asking, `:kept` for what it saved to the memory, `:brief` for a change to its project's brief), with the question it was for.
  """
  def step(id, ask, choice) do
    locked(fn ->
      case List.pop_at(turns(id), -1) do
        {%{"who" => "you"} = asked, before} ->
          step = ask |> Map.take(~w(title command detail why every memory secrets files brief)) |> Map.put("choice", to_string(choice))
          save(id, before ++ [Map.update(asked, "steps", [step], &(&1 ++ [step]))])

        _ ->
          :ok
      end
    end)
  end

  @doc "Keeps a picture a tool gave while chat `id` is being answered, until the chat is deleted. `title` is the step's."
  def picture(id, title, bytes) do
    with {:ok, %{"kind" => "image"} = file} <- Files.add(title, bytes) do
      Files.sent([file])
      step(id, %{"title" => title, "files" => [file]}, :picture)
    end
  end

  @doc "The pictures tools gave for what's being answered now: `[%{\"chat\", \"title\", \"files\"}]`."
  def pictures do
    for %{"id" => id, "working" => true} <- list(),
        %{"choice" => "picture"} = step <- (List.last(turns(id)) || %{})["steps"] || [],
        do: Map.put(step, "chat", id)
  end

  @doc "Whether there's anything to draw between the question and its answer that wasn't asked, for what's being answered in chat `id`."
  def ran?(id), do: Enum.any?(List.last(turns(id))["steps"] || [], &(&1["choice"] in ~w(auto kept picture brief)))

  @doc "Keeps a change to the brief of chat `id`'s project, as `Projects.change_brief/3` gives it, so it can be undone."
  def brief(id, change) do
    change = Map.put(change, "id", Base.url_encode64(:crypto.strong_rand_bytes(6), padding: false))
    step(id, %{"title" => "Changed the brief of #{change["name"]}", "brief" => change}, :brief)
  end

  @doc "Takes back a change to a brief that chat `id` made, and notes it there."
  def undo_brief(id, change) do
    steps = Enum.flat_map(turns(id), &(&1["steps"] || []))

    case Enum.find(steps, &(&1["brief"]["id"] == change and change != nil and !&1["undone"])) do
      nil ->
        {:error, "That change isn't there any more."}

      %{"brief" => brief} ->
        with {:ok, _} <- Projects.restore_brief(brief["project"], brief) do
          undo(id, &(&1["brief"]["id"] == change))
          {:ok, %{}}
        end
    end
  end

  @doc "Notes in chat `id` that something it kept in the memory has been taken back."
  def undone(id, memory), do: undo(id, &(&1["memory"] == memory))

  defp undo(id, which) do
    locked(fn -> if get(id), do: save(id, Enum.map(turns(id), &undo_steps(&1, which))) end)
  end

  defp undo_steps(%{"steps" => [_ | _] = steps} = turn, which),
    do: %{turn | "steps" => Enum.map(steps, &if(which.(&1), do: Map.put(&1, "undone", true), else: &1))}

  defp undo_steps(turn, _), do: turn

  @doc "Keeps the reply to the last thing asked in chat `id`."
  def answer(id, reply) do
    widget = about(nil, reply)

    # What was asked was about the widget it made or changed, too.
    if widget do
      locked(fn ->
        case List.pop_at(turns(id), -1) do
          {%{"who" => "you"} = asked, before} -> save(id, before ++ [Map.put(asked, "widget", widget)])
          _ -> :ok
        end
      end)
    end

    asked = List.last(turns(id))
    add(id, [%{"who" => "whittle", "reply" => trimmed(reply), "widget" => widget || (asked && asked["widget"]), "files" => []}])
  end

  @doc "Adds a message and its reply, to chat `id` or the one for questions from elsewhere."
  def add_both(text, reply, id \\ nil), do: text |> to_string() |> then(&ask(id, &1)) |> answer(reply)

  defp elsewhere do
    if get(@elsewhere) == nil, do: made(@elsewhere, "From Raycast")
    @elsewhere
  end

  defp add(id, new) do
    locked(fn ->
      index = index()
      last = index["last"]
      new = for {turn, n} <- Enum.with_index(new, 1), do: Map.merge(turn, %{"id" => last + n, "at" => now()})

      # Deleted meanwhile, it isn't brought back.
      if Enum.any?(index["chats"], &(&1["id"] == id)) do
        all = turns(id) ++ new
        {dropped, kept} = Enum.split(all, max(length(all) - @keep, 0))
        Files.remove(files(dropped))
        save(id, kept)
        chats = Enum.map(index["chats"], &if(&1["id"] == id, do: Map.put(&1, "at", now()), else: &1))
        put(%{index | "last" => last + length(new), "chats" => chats})
      end
    end)
  end

  @doc """
  The latest turns, oldest first, and whether there are earlier ones. Options:
  `limit:` (10), `before:` an id, `chat:` an id, and `widget:` a name, for that
  widget's thread. With no chat, they're from all of them.
  """
  def page(opts \\ []) do
    limit = opts |> Keyword.get(:limit, 10) |> max(1) |> min(@keep)
    at = opts[:chat] && Enum.find_value(index()["chats"], &(&1["id"] == opts[:chat] && &1["at"]))

    from =
      if opts[:chat] && !opts[:widget],
        do: turns(opts[:chat]),
        else: index()["chats"] |> Enum.flat_map(&turns(&1["id"])) |> Enum.sort_by(& &1["id"])

    turns =
      Enum.filter(from, fn t ->
        (!opts[:before] or t["id"] < opts[:before]) and (!opts[:widget] or t["widget"] == opts[:widget])
      end)

    %{
      # When it was last added to, read before the turns: an open page draws them again when this is another.
      "at" => at,
      "turns" => Enum.take(turns, -limit),
      "more" => length(turns) > limit,
      "working" => opts[:chat] != nil and working?(opts[:chat])
    }
  end

  @doc "What was asked first in each of Whittle's sessions an answer kept: `%{session => question}`. A chat goes on in the same one."
  def sessions do
    for chat <- index()["chats"],
        [%{"who" => "you", "reply" => asked}, %{"reply" => %{"session" => id}}] <- Enum.chunk_every(turns(chat["id"]), 2, 1, :discard),
        reduce: %{},
        do: (all -> Map.put_new(all, id, if(asked in [nil, ""], do: "About a file", else: asked)))
  end

  @doc """
  What was said last in a chat, as `WhittleAssistant.Chat.say/4` takes it. The page says the same of what it shows.
  With `:all`, everything that's kept of it, for `thread:`, with each large answer's `"session"` and the ids of what was attached.
  """
  def said(id, last \\ 6)

  def said(id, :all) do
    turns = turns(id)

    for {turn, said} <- Enum.zip(turns, Enum.map(turns, &words/1)) do
      session = if is_map(turn["reply"]) and is_binary(turn["reply"]["session"]), do: %{"session" => turn["reply"]["session"]}, else: %{}
      said |> Map.merge(session) |> Map.put("files", Enum.map(turn["files"] || [], & &1["id"]))
    end
  end

  def said(id, last), do: id |> turns() |> Enum.take(-last) |> Enum.map(&words/1)

  defp words(turn) do
    reply = turn["reply"]

    text =
      cond do
        turn["who"] == "you" -> Enum.join([reply | attached(turn["files"])] |> Enum.reject(&(&1 in [nil, ""])), "\n")
        is_map(reply) -> Enum.find([reply["text"], reply["result"]["answer"], reply["result"]["output"]], "", &(&1 not in [nil, ""]))
        true -> ""
      end

    # Which model answered says who the next message is likely for.
    said = %{"role" => turn["who"], "text" => to_string(text)}
    if is_map(reply) and is_binary(reply["model"]), do: Map.put(said, "model", reply["model"]), else: said
  end

  defp attached(files) when files in [nil, []], do: []
  defp attached(files), do: ["[Attached: #{Enum.map_join(files, ", ", & &1["name"])}]"]

  @doc "What was attached lately in a chat, the newest message's first, so a question after it can still be about it."
  def recent_files(id) do
    turns(id)
    |> Enum.take(-6)
    |> Enum.reverse()
    |> Enum.find_value([], &(&1["files"] not in [nil, []] && &1["files"]))
  end

  # What was attached, and the pictures tools gave.
  defp files(turns), do: Enum.flat_map(turns, &((&1["files"] || []) ++ Enum.flat_map(&1["steps"] || [], fn s -> s["files"] || [] end)))

  # ---- Kept ----

  defp index do
    case read(file()) do
      %{"chats" => _, "last" => _} = index -> index
      _ -> first()
    end
  end

  # Before there were chats, there was one.
  defp first do
    case read(old()) do
      [_ | _] = turns ->
        locked(fn ->
          asked = Enum.find_value(turns, "", &(&1["who"] == "you" && &1["reply"]))
          last = List.last(turns)
          save("first", turns)
          index = %{"last" => last["id"], "chats" => [%{"id" => "first", "title" => title(asked), "at" => last["at"] || now()}]}
          put(index)
          File.rm(old())
          index
        end)

      _ ->
        %{"last" => 0, "chats" => []}
    end
  end

  # An id is one of the index's, or it's nobody's: it's part of a path.
  defp turns(id) do
    with true <- is_binary(id) and id =~ ~r/\A[A-Za-z0-9_-]{1,40}\z/,
         turns when is_list(turns) <- read(file(id)),
         do: turns,
         else: (_ -> [])
  end

  defp read(file) do
    with {:ok, body} <- File.read(file), {:ok, value} <- JSON.decode(body), do: value, else: (_ -> nil)
  end

  defp put(index), do: WhittleAssistant.write!(file(), JSON.encode!(index))
  defp save(id, turns), do: WhittleAssistant.write!(file(id), JSON.encode!(turns))

  # The same process may take it again, from inside it.
  defp locked(fun), do: :global.trans({__MODULE__, self()}, fun, [node()])

  # To the microsecond, so two chats used right after each other keep their order.
  defp now, do: DateTime.utc_now() |> DateTime.to_iso8601()

  defp about(_, %{"widget" => %{"name" => name}}), do: name

  defp about(text, _) do
    case Regex.run(~r/^\s*@([a-z0-9][a-z0-9-]{0,39})\s/, to_string(text)) do
      [_, name] -> name
      _ -> nil
    end
  end

  # An answer too big to keep, such as a long command's output, keeps its words.
  defp trimmed(reply) do
    if byte_size(JSON.encode!(reply)) > @big,
      do: reply |> Map.take(~w(kind model text request panel session)) |> Map.put_new("text", "That answer was too long to keep."),
      else: reply
  end
end
