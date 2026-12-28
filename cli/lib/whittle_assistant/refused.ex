defmodule WhittleAssistant.Refused do
  @moduledoc """
  The changes to widgets the large model said nothing in the kit can do, with
  why, so what to add to the kit next can be read rather than guessed. The last
  #{100} are kept in `refused.json`, on this computer, readable only by this
  user, until they're cleared or every chat is deleted. Nothing sends them
  anywhere.
  """

  @keep 100

  defp file, do: Path.join(WhittleAssistant.home(), "refused.json")

  @doc "Every one kept, the oldest first: `%{\"at\", \"widget\", \"asked\", \"why\"}`."
  def list do
    with {:ok, body} <- File.read(file()), {:ok, all} when is_list(all) <- JSON.decode(body), do: all, else: (_ -> [])
  end

  def add(widget, asked, why) do
    one = %{"at" => DateTime.to_iso8601(DateTime.utc_now(:second)), "widget" => widget, "asked" => asked, "why" => why}
    # Two chats can be told no at once.
    locked(fn -> WhittleAssistant.write!(file(), JSON.encode!(Enum.take(list() ++ [one], -@keep))) end)
    :ok
  end

  def clear do
    locked(fn -> File.rm(file()) end)
    :ok
  end

  defp locked(fun), do: :global.trans({__MODULE__, self()}, fun, [node()])
end
