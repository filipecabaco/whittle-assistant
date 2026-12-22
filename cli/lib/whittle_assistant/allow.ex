defmodule WhittleAssistant.Allow do
  @moduledoc """
  What the large model may do without asking, in `allowed.json`. An entry is a
  command, such as `gh pr list`, or, for what isn't a command, the name Whittle
  gives it (`Always allow web_fetch example.com here`).

  A command is allowed when it is an entry exactly, or when it starts with an
  entry's words and is one plain command: with anything that could run a
  second one (`;`, `|`, `&`, `$`, a redirect, a new line), only the exact
  entry counts. Only the person adds to the list.
  """

  @second ~r/[;&|<>`$()\\\n\r]/

  defp file, do: Path.join(WhittleAssistant.home(), "allowed.json")

  def list do
    with {:ok, body} <- File.read(file()), {:ok, entries} when is_list(entries) <- JSON.decode(body) do
      Enum.filter(entries, &is_binary/1)
    else
      _ -> []
    end
  end

  def add(entry) do
    case String.trim(to_string(entry)) do
      "" -> {:error, "Type a command to allow, such as gh pr list."}
      entry when byte_size(entry) > 500 -> {:error, "That's too long to allow."}
      entry -> save(Enum.uniq(list() ++ [entry]))
    end
  end

  def remove(entry), do: save(list() -- [entry])

  def allowed?(command) do
    command = String.trim(command)
    words = String.split(command)
    plain? = not (command =~ @second)

    Enum.any?(list(), fn entry ->
      entry == command or (plain? and not (entry =~ @second) and List.starts_with?(words, String.split(entry)))
    end)
  end

  defp save(entries) do
    WhittleAssistant.write!(file(), JSON.encode!(entries))
    {:ok, %{"allowed" => entries}}
  end
end
