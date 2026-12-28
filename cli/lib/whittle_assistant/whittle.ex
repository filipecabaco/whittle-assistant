defmodule WhittleAssistant.Whittle do
  @moduledoc """
  Runs the `whittle` command, the only thing a widget talks to. It uses only
  the commands Whittle's README calls stable for apps, with `--json`.

  Tests swap the program for a fake with `config :whittle_assistant, :exec`.
  """

  @timeout 120_000

  @doc """
  Runs `whittle ARGS` in `folder` (`~/.whittle` unless given) and decodes the
  JSON it prints: `{:ok, value}`, or `{:error, why}` with what Whittle said.
  """
  def run(args, opts \\ []) do
    with {:ok, out} <- text(args, opts), do: out |> decode() |> WhittleAssistant.Design.shape()
  end

  @doc """
  Runs `whittle ARGS` with one line on its input, for what mustn't be seen in its
  arguments, such as a token: `{:ok, text}` or `{:error, why}`.
  """
  def given(args, line) do
    case Application.get_env(:whittle_assistant, :given, &piped/2).(args, line) do
      {:error, why} -> {:error, why}
      {out, 0} -> {:ok, out}
      {out, _} -> {:error, said(out, "Whittle stopped without saying why.")}
    end
  end

  defp piped(args, line) do
    case program() do
      nil ->
        {:error, "Whittle isn't installed. Install it: curl -fsSL https://filipecabaco.github.io/whittle/install.sh | sh"}

      bin ->
        port =
          Port.open({:spawn_executable, bin}, [:binary, :exit_status, :stderr_to_stdout, args: args, env: [{~c"LANG", ~c"en_US.UTF-8"}]])

        Port.command(port, line <> "\n")
        heard(port, "")
    end
  rescue
    # What went wrong could say the line, so only that it did is passed on.
    _ -> {:error, "Whittle couldn't be given that. Try again."}
  end

  defp heard(port, out) do
    receive do
      {^port, {:data, data}} -> heard(port, out <> data)
      {^port, {:exit_status, status}} -> {out, status}
    after
      30_000 ->
        Port.close(port)
        {:error, "Whittle took too long to save it. Is the Keychain locked?"}
    end
  end

  @doc "Runs `whittle ARGS` as `run/2` does, and gives what it printed: `{:ok, text}` or `{:error, why}`."
  def text(args, opts \\ []) do
    folder = opts[:folder] || Path.expand("~/.whittle")
    if !opts[:folder], do: File.mkdir_p(folder)
    if File.dir?(folder), do: ran(args, folder, opts[:longest] || @timeout), else: {:error, "The folder #{folder} isn't there any more."}
  end

  defp ran(args, folder, longest) do
    task = Task.async(fn -> exec().(args, folder) end)

    case Task.yield(task, longest) || Task.shutdown(task, :brutal_kill) do
      {:ok, {:error, why}} -> {:error, why}
      {:ok, {out, 0}} -> {:ok, out}
      {:ok, {out, _}} -> {:error, said(out, "Whittle stopped without saying why.")}
      nil -> {:error, "Whittle took longer than #{div(longest, 60_000)} minutes, so it was stopped."}
    end
  end

  # Whittle prints what it's doing on stderr, such as a chain's steps, and its JSON on one line last.
  defp decode(out) do
    line = out |> String.split("\n", trim: true) |> List.last() || ""

    case JSON.decode(line) do
      {:ok, value} ->
        {:ok, value}

      _ ->
        {:error,
         "This version of Whittle is too old for the assistant. Update it: curl -fsSL https://filipecabaco.github.io/whittle/install.sh | sh"}
    end
  end

  defp said(out, otherwise), do: if(String.trim(out) == "", do: otherwise, else: String.trim(out))

  defp exec, do: Application.get_env(:whittle_assistant, :exec, &system/2)

  defp system(args, folder) do
    case program() do
      nil ->
        {:error, "Whittle isn't installed. Install it: curl -fsSL https://filipecabaco.github.io/whittle/install.sh | sh"}

      bin ->
        # An MCP server that's added is found on this PATH, and run with it.
        env = [{"LANG", "en_US.UTF-8"}, {"PWD", folder}, {"PATH", WhittleAssistant.Terminal.path_var()}]
        System.cmd(bin, args, cd: folder, stderr_to_stdout: true, env: env)
    end
  end

  @doc "Where whittle is, or nil."
  def program do
    System.find_executable("whittle") ||
      Enum.find([Path.expand("~/.local/bin/whittle")], &File.exists?/1)
  end
end
