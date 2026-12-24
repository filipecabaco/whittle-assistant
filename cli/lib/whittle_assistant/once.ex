defmodule WhittleAssistant.Once do
  @moduledoc """
  Runs the same thing once at a time while the assistant serves. A board can be
  open in the app and a browser tab at once, each asking every
  so often: a run that asks exactly what one already running asks waits for that
  one's answer rather than starting `whittle` again.

  Only for what changes nothing (a board's run, without `"yes"`). Outside a
  server, as in a one-off command, `run/2` just calls the function.
  """

  use GenServer

  @doc "Starts it for this server, unless it's started already."
  def start_link do
    case GenServer.start_link(__MODULE__, nil, name: __MODULE__) do
      {:error, {:already_started, pid}} -> {:ok, pid}
      started -> started
    end
  end

  @doc """
  What `fun` returns. While a call with the same `key` is running, it waits for
  that one and returns what it returned.
  """
  def run(key, fun) do
    case GenServer.whereis(__MODULE__) do
      nil ->
        fun.()

      pid ->
        case GenServer.call(pid, {:run, key, fun}, :infinity) do
          {:ok, value} -> value
          {:exit, reason} -> exit(reason)
        end
    end
  end

  @impl true
  def init(nil), do: {:ok, %{}}

  # The state: each key running, the process running it and who waits for it.
  @impl true
  def handle_call({:run, key, fun}, from, running) do
    case running do
      %{^key => {ref, waiting}} ->
        {:noreply, Map.put(running, key, {ref, [from | waiting]})}

      _ ->
        {_, ref} = spawn_monitor(fn -> exit({:done, fun.()}) end)
        {:noreply, Map.put(running, key, {ref, [from]})}
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _, reason}, running) do
    case Enum.find(running, fn {_, {r, _}} -> r == ref end) do
      {key, {_, waiting}} ->
        reply = with({:done, value} <- reason, do: {:ok, value}, else: (_ -> {:exit, reason}))
        Enum.each(waiting, &GenServer.reply(&1, reply))
        {:noreply, Map.delete(running, key)}

      nil ->
        {:noreply, running}
    end
  end
end
