defmodule WhittleAssistant.Terminal do
  @moduledoc """
  Runs what Whittle asks to have run for the large model, as ACP's terminal.
  Whatever changes something or goes online has been agreed to first; see
  `WhittleAssistant.Large`.
  """

  @timeout 120_000
  @most 1_000_000

  @doc "Runs `program` with `args` in `folder`: `%{\"output\", \"truncated\", \"exit\"}`."
  def run(program, args, folder, limit \\ @most) do
    limit = if is_integer(limit) and limit > 0, do: min(limit, @most), else: @most
    task = Task.async(fn -> exec(program, args, folder) end)

    {output, exit} =
      case Task.yield(task, @timeout) || Task.shutdown(task, :brutal_kill) do
        {:ok, {output, code}} -> {output, %{"exitCode" => code}}
        _ -> {"It took longer than two minutes, so it was stopped.", %{"signal" => "timeout"}}
      end

    size = byte_size(output)
    kept = if size > limit, do: binary_part(output, size - limit, limit), else: output
    %{"output" => String.replace_invalid(kept), "truncated" => size > limit, "exit" => exit}
  end

  defp exec(program, args, folder) do
    case if(Path.type(program) == :absolute, do: program, else: System.find_executable(program)) do
      nil -> {"#{program} isn't installed.", 127}
      path -> run_in(path, args, folder)
    end
  rescue
    e -> {Exception.message(e), 126}
  end

  # A port of its own, not `System.cmd/3`: when this process is stopped, what it was running has to end with it.
  defp run_in(path, args, folder) do
    env = for {name, value} <- [{"PATH", path_var()}, {"PWD", folder}], do: {String.to_charlist(name), String.to_charlist(value)}
    port = Port.open({:spawn_executable, path}, [:binary, :exit_status, :stderr_to_stdout, :hide, args: args, cd: folder, env: env])
    me = self()
    # What's ended already has no number.
    watcher = with {:os_pid, pid} <- Port.info(port, :os_pid), do: spawn(fn -> watch(me, pid) end)
    said = read(port, [])
    if is_pid(watcher), do: send(watcher, :ended)
    said
  end

  defp read(port, said) do
    receive do
      {^port, {:data, data}} -> read(port, [said, data])
      {^port, {:exit_status, code}} -> {IO.iodata_to_binary(said), code}
    end
  end

  defp watch(owner, pid) do
    ref = Process.monitor(owner)

    receive do
      :ended -> :ok
      {:DOWN, ^ref, _, _, _} -> System.cmd("/bin/kill", ["-TERM" | Enum.map(tree(pid), &to_string/1)], stderr_to_stdout: true)
    end
  end

  # It and all it started, found before any of them ends.
  defp tree(pid) do
    {said, _} = System.cmd("/usr/bin/pgrep", ["-P", to_string(pid)], stderr_to_stdout: true)
    [pid | said |> String.split() |> Enum.flat_map(&tree(String.to_integer(&1)))]
  end

  @doc "PATH for what's run. An app opened from the Finder has only the system's, so where tools usually are is added."
  def path_var do
    home = System.user_home!()
    have = String.split(System.get_env("PATH", "/usr/bin:/bin"), ":")
    more = ["#{home}/.local/share/mise/shims", "#{home}/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
    Enum.join(Enum.uniq(have ++ more), ":")
  end
end
