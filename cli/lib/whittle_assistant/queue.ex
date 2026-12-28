defmodule WhittleAssistant.Queue do
  @moduledoc """
  What's typed in a chat while Whittle is still answering there. It's kept with
  the chat (`chats.json`), so it's still there after another page, or after the
  app has been closed, and it goes once the answer is done.

  What's waiting goes together, as one message. One that starts with `/` or `@`
  goes on its own, as that's how Whittle knows what it's for, and so does what
  would make the message longer than one can be.
  """

  alias WhittleAssistant.{Files, History}

  @most 50
  @files 6

  @doc "Adds a message to chat `id`'s queue. `panel` is the one it was typed over."
  def add(id, text, files, panel) do
    item = %{"id" => Base.url_encode64(:crypto.strong_rand_bytes(6), padding: false), "text" => text, "files" => files, "panel" => panel}
    Files.sent(files)

    History.queue(id, fn
      waiting when length(waiting) >= @most -> {{:error, "#{@most} messages are waiting already. Let some go first."}, waiting}
      waiting -> {:ok, waiting ++ [item]}
    end)
  end

  @doc "Takes one out, without sending it. What was attached to it is kept, as it may go back where it was typed."
  def drop(id, item) do
    History.queue(id, fn waiting ->
      left = Enum.reject(waiting, &(&1["id"] == item))
      {if(left == waiting, do: {:error, "That's been sent already."}, else: :ok), left}
    end)
  end

  @doc "Takes what goes next out of the queue: `%{\"text\", \"files\", \"panel\"}`, or nil when nothing's waiting."
  def take(id, most) do
    case History.queue(id, &next(&1, most)) do
      [_ | _] = items ->
        %{
          "text" => items |> Enum.map(& &1["text"]) |> Enum.reject(&(&1 == "")) |> Enum.join("\n\n"),
          "files" => Enum.flat_map(items, & &1["files"]),
          "panel" => List.last(items)["panel"]
        }

      _ ->
        nil
    end
  end

  @doc "Whether anything is waiting in chat `id`."
  def waiting?(id), do: History.queue(id, &{&1 != [], &1}) == true

  @doc false
  def next([], _), do: {[], []}

  def next([first | rest], most) do
    if alone?(first), do: {[first], rest}, else: together(rest, [first], most)
  end

  defp together([item | rest] = waiting, taken, most) do
    all = [item | taken]
    long = all |> Enum.map(&(byte_size(&1["text"]) + 2)) |> Enum.sum()
    files = all |> Enum.map(&length(&1["files"])) |> Enum.sum()

    if alone?(item) or long > most or files > @files,
      do: {Enum.reverse(taken), waiting},
      else: together(rest, all, most)
  end

  defp together([], taken, _), do: {Enum.reverse(taken), []}

  defp alone?(%{"text" => text}), do: String.starts_with?(text, ["/", "@"])
end
