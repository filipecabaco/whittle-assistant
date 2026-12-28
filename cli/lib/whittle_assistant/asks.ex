defmodule WhittleAssistant.Asks do
  @moduledoc """
  What's waiting for the person's yes or no. The process doing the work waits
  here; the page lists what's waiting and answers it. Unanswered for five
  minutes, it's a no. What's asked from a chat says which (`"chat"`). One of an MCP
  server's tools (`"tool"`) can be allowed for the rest of that chat, until the
  assistant stops.
  """

  @wait 300_000
  @choices %{"once" => :once, "always" => :always, "chat" => :chat, "no" => :no}

  # Held by an Agent, as the request that asks and the one that answers are different processes.
  defp store do
    case Agent.start(fn -> %{} end, name: __MODULE__) do
      {:ok, pid} -> pid
      {:error, {:already_started, pid}} -> pid
    end
  end

  @doc "Puts `ask` to the person and waits: `:once`, `:always`, `:chat` or `:no`."
  def wait(ask, timeout \\ @wait) do
    id = Base.url_encode64(:crypto.strong_rand_bytes(9))
    me = self()
    Agent.update(store(), &Map.put(&1, id, {me, ask}))

    try do
      receive do
        {:answer, ^id, choice} -> choice
      after
        timeout -> :no
      end
    after
      Agent.update(store(), &Map.delete(&1, id))
    end
  end

  @doc "Whether `ask` is for a tool that was allowed for the rest of its chat."
  def allowed?(%{"chat" => chat, "tool" => tool}) when is_binary(chat) and is_binary(tool),
    do: Agent.get(store(), &is_map_key(&1, {chat, tool}))

  def allowed?(_), do: false

  def list do
    for {id, {pid, ask}} <- Agent.get(store(), & &1), Process.alive?(pid), do: Map.put(ask, "id", id)
  end

  def answer(id, choice) when is_map_key(@choices, choice) do
    case {Agent.get(store(), & &1[id]), choice} do
      {{pid, %{"chat" => chat, "tool" => tool}}, "chat"} when is_binary(chat) and is_binary(tool) ->
        Agent.update(store(), &Map.put(&1, {chat, tool}, true))
        send(pid, {:answer, id, :chat})
        {:ok, %{}}

      {{_, _}, "chat"} ->
        {:error, "That can't be allowed for a whole chat."}

      {{pid, _}, _} ->
        send(pid, {:answer, id, @choices[choice]})
        {:ok, %{}}

      {nil, _} ->
        {:error, "That isn't waiting any more."}
    end
  end

  def answer(_, _), do: {:error, "Say once, always, chat or no."}
end
