defmodule WhittleAssistant.Lent do
  @moduledoc """
  The tools the assistant lends the large model in a project's chat, as an MCP
  server of its own at `/mcp`: one reads the project, one changes its brief.
  The name and the folders stay the person's.

  Whittle is given a token with the address, for one chat and its project. It's
  good only while that chat is being answered, and with this run's key. Whittle
  asks before the brief changes, or in auto mode goes ahead, and the chat shows
  what changed, with Undo.
  """

  alias WhittleAssistant.{History, Projects}

  @name "whittle_project"
  @salt "project tools"
  @version "2025-06-18"

  @doc "What Whittle calls the server, which starts the title of what its tools do."
  def name, do: @name

  @doc "The server for chat `chat` in project `project`, as ACP takes one: at `port`, with a token signed with `key`."
  def server(key, port, chat, project) do
    token = Plug.Crypto.sign(key, @salt, {chat, project})

    %{
      "type" => "http",
      "name" => @name,
      "url" => "http://127.0.0.1:#{port}/mcp",
      "headers" => [%{"name" => "authorization", "value" => "Bearer " <> token}]
    }
  end

  @doc "The chat and the project a token is for, `{:ok, {chat, project}}`, or `:error` once that chat isn't being answered."
  def check(key, "Bearer " <> token) do
    with {:ok, {chat, project}} <- Plug.Crypto.verify(key, @salt, token, max_age: :infinity),
         true <- History.working?(chat),
         do: {:ok, {chat, project}},
         else: (_ -> :error)
  end

  def check(_, _), do: :error

  @doc "Answers one message, or gives nil for a notice, which has no answer."
  def answer(%{"id" => id, "method" => method} = message, who) do
    case reply(method, message["params"] || %{}, who) do
      {:ok, result} -> %{"jsonrpc" => "2.0", "id" => id, "result" => result}
      {:error, code, why} -> %{"jsonrpc" => "2.0", "id" => id, "error" => %{"code" => code, "message" => why}}
    end
  end

  def answer(_, _), do: nil

  defp reply("initialize", _, _) do
    {:ok,
     %{
       "protocolVersion" => @version,
       "capabilities" => %{"tools" => %{}},
       "serverInfo" => %{"name" => @name, "version" => to_string(Application.spec(:whittle_assistant, :vsn))},
       "instructions" => "Reads the project this chat is in, and keeps its brief up to date."
     }}
  end

  defp reply("ping", _, _), do: {:ok, %{}}
  defp reply("tools/list", _, _), do: {:ok, %{"tools" => tools()}}

  defp reply("tools/call", %{"name" => name} = params, who) do
    args = if is_map(params["arguments"]), do: params["arguments"], else: %{}

    case call(name, args, who) do
      {:ok, text} -> {:ok, said(text, false)}
      {:error, why} -> {:ok, said(why, true)}
    end
  end

  defp reply(_, _, _), do: {:error, -32_601, "Not offered."}

  defp said(text, error?), do: %{"content" => [%{"type" => "text", "text" => text}], "isError" => error?}

  defp tools do
    [
      %{
        "name" => "read_project",
        "title" => "Read the project",
        "description" => "The project this chat is in, as it is now: its name, its folders and its whole brief.",
        "inputSchema" => %{"type" => "object", "properties" => %{}},
        "annotations" => %{"readOnlyHint" => true}
      },
      %{
        "name" => "change_brief",
        "title" => "Change the brief",
        "description" =>
          "Changes the project's brief, which every chat in the project starts with. To replace part of it, give that part in old, word for word, and what takes its place in new. To add to its end, give only new.",
        "inputSchema" => %{
          "type" => "object",
          "properties" => %{
            "old" => %{"type" => "string", "description" => "The part to replace, exactly as the brief has it. Leave it out to add."},
            "new" => %{"type" => "string", "description" => "The text to put there. Empty takes the old part out."}
          },
          "required" => ["new"]
        },
        # What was there can be put back, with Undo.
        "annotations" => %{"readOnlyHint" => false, "destructiveHint" => false}
      }
    ]
  end

  defp call("read_project", _, {_, project}) do
    case Projects.get(project) do
      nil -> {:error, "That project is gone."}
      p -> {:ok, "Name: #{p["name"]}\nFolders: #{folders(p["folders"])}\n#{brief(p["brief"])}"}
    end
  end

  defp call("change_brief", args, {chat, project}) do
    with {:ok, change} <- Projects.change_brief(project, args["old"], args["new"]) do
      History.brief(chat, change)
      {:ok, "Changed. #{brief(change["after"])}"}
    end
  end

  defp call(name, _, _), do: {:error, "There's no tool called #{name}."}

  defp folders([]), do: "none"
  defp folders(all), do: Enum.join(all, ", ")

  defp brief(""), do: "The brief is empty."
  defp brief(text), do: "The brief is now:\n#{text}"
end
