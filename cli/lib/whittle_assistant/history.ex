defmodule WhittleAssistant.History do
  @moduledoc """
  The chat so far, kept on this computer in `chat.json`, readable only by this
  user. Each turn is `%{"id", "at", "who" => "you" | "whittle", "reply",
  "widget"}`: what was typed or the reply as the page draws it, and the widget
  it was about, so each widget has a thread of its own. Only the last #{200}
  turns are kept.
  """

  @keep 200
  @big 100_000

  def file, do: Path.join(WhittleAssistant.home(), "chat.json")

  @doc "Adds a message and its reply."
  def add(text, reply) do
    widget = about(text, reply)

    locked(fn ->
      turns = all()
      last = if turns == [], do: 0, else: List.last(turns)["id"]
      at = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

      new =
        for {who, said, n} <- [{"you", text, 1}, {"whittle", trimmed(reply), 2}],
            do: %{"id" => last + n, "at" => at, "who" => who, "reply" => said, "widget" => widget}

      save(Enum.take(turns ++ new, -@keep))
    end)
  end

  @doc """
  The latest turns, oldest first, and whether there are earlier ones. Options:
  `limit:` (10), `before:` an id, `widget:` a name, for that widget's thread.
  """
  def page(opts \\ []) do
    limit = opts |> Keyword.get(:limit, 10) |> max(1) |> min(@keep)

    turns =
      Enum.filter(all(), fn t ->
        (!opts[:before] or t["id"] < opts[:before]) and (!opts[:widget] or t["widget"] == opts[:widget])
      end)

    %{"turns" => Enum.take(turns, -limit), "more" => length(turns) > limit}
  end

  def clear, do: locked(fn -> File.rm(file()) end)

  defp all do
    with {:ok, body} <- File.read(file()), {:ok, turns} when is_list(turns) <- JSON.decode(body) do
      turns
    else
      _ -> []
    end
  end

  defp save(turns), do: WhittleAssistant.write!(file(), JSON.encode!(turns))

  defp locked(fun), do: :global.trans({__MODULE__, self()}, fun, [node()])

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
      do: reply |> Map.take(~w(kind model text request panel)) |> Map.put_new("text", "That answer was too long to keep."),
      else: reply
  end
end
