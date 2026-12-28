defmodule WhittleAssistant.Stop do
  @moduledoc """
  Runs an answer so it can be stopped half way. It's done in a process of its
  own, and when that's stopped everything it had started ends: Whittle, whose
  input closes, and a command it was running (`WhittleAssistant.Terminal`).
  """

  @doc "What `fun` gives, or `{:stopped, how}` when `ask/2` stopped it first."
  def run(fun) do
    task =
      Task.async(fn ->
        try do
          {:done, fun.()}
        catch
          kind, why -> {:crashed, kind, why, __STACKTRACE__}
        end
      end)

    ref = task.ref

    receive do
      {^ref, said} ->
        Process.demonitor(ref, [:flush])

        case said do
          {:done, value} -> value
          {:crashed, kind, why, stack} -> :erlang.raise(kind, why, stack)
        end

      {__MODULE__, how} ->
        Task.shutdown(task, :brutal_kill)
        {:stopped, how}
    end
  end

  @doc "Stops what `pid` is running with `run/1`. `how` is what's to come after it: `\"send\"` for the queue, or `\"keep\"`."
  def ask(pid, how), do: send(pid, {__MODULE__, how})

  @doc "Drops a stop that came after what it was for had ended."
  def forget do
    receive do
      {__MODULE__, _} -> forget()
    after
      0 -> :ok
    end
  end
end
