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
      path -> System.cmd(path, args, cd: folder, stderr_to_stdout: true, env: [{"PATH", path_var()}, {"PWD", folder}])
    end
  rescue
    e -> {Exception.message(e), 126}
  end

  @doc "PATH for what's run. An app opened from the Finder has only the system's, so where tools usually are is added."
  def path_var do
    home = System.user_home!()
    have = String.split(System.get_env("PATH", "/usr/bin:/bin"), ":")
    more = ["#{home}/.local/share/mise/shims", "#{home}/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
    Enum.join(Enum.uniq(have ++ more), ":")
  end
end
