defmodule WhittleAssistant do
  @moduledoc """
  Whittle Assistant: a panel of widgets you can edit, and a chat with Whittle
  that answers with components and makes new widgets, all on Whittle's models on
  this Mac. Widgets (`WhittleAssistant.Widgets`), the panel's layout
  (`WhittleAssistant.Panel`), the chat (`WhittleAssistant.Chat`) and the Raycast
  extension are installed by the same installer and kept in the same folder.
  """

  @install "curl -fsSL https://filipecabaco.github.io/whittle-assistant/install.sh | sh"

  @doc "The line that installs or updates everything."
  def install, do: @install

  @doc """
  Where everything is kept: `~/.local/share/whittle-assistant`, or
  `WHITTLE_ASSISTANT_HOME`. The installer moves an older `whittle-apps` folder here.
  """
  def home, do: System.get_env("WHITTLE_ASSISTANT_HOME") || Path.expand("~/.local/share/whittle-assistant")

  @doc """
  Where Whittle's models run, as the pages say it: "this Mac", unless the app
  that holds the assistant names its own (`config :whittle_assistant, :place`).
  """
  def place, do: Application.get_env(:whittle_assistant, :place, "this Mac")

  @doc "Three requests an empty panel or chat offers (`config :whittle_assistant, :starts`)."
  def starts,
    do:
      Application.get_env(:whittle_assistant, :starts, [
        "battery and disk",
        "the time in Tokyo and Lisbon",
        "which docker containers are running"
      ])

  @doc """
  Pages of the app that holds the assistant, added to the rail as
  `%{href, label, icon}`, where icon is an SVG's paths on a 24 grid
  (`config :whittle_assistant, :links`). None on a Mac.
  """
  def links, do: Application.get_env(:whittle_assistant, :links, [])

  @doc """
  How often a new widget asks again, in seconds: 30, unless the app that holds
  the assistant says otherwise (`config :whittle_assistant, :every`), as a phone
  does to spare its battery.
  """
  def every, do: Application.get_env(:whittle_assistant, :every, 30)

  @doc """
  Whether there's a page to look after Whittle: only where Whittle is a program
  on this computer, so not in an app that runs the models itself.
  """
  def manage?, do: Application.get_env(:whittle_assistant, :manage, place() == "this Mac")

  @doc "Whether the rail links to the components gallery (`config :whittle_assistant, :components`)."
  def components?, do: Application.get_env(:whittle_assistant, :components, true)

  @doc "Writes a file whole or not at all, readable only by this user."
  def write!(file, body) do
    File.mkdir_p!(Path.dirname(file))
    draft = file <> ".#{System.unique_integer([:positive])}"
    # Closed to others before anything goes in.
    File.write!(draft, "")
    File.chmod!(draft, 0o600)
    File.write!(draft, body)
    File.rename!(draft, file)
  end

  @doc "Where the installer puts the Raycast extension."
  def raycast, do: Path.join(home(), "raycast")

  @doc "The Raycast extension's version, if it's installed: `{:ok, version}` or `:error`."
  def raycast_version do
    with {:ok, body} <- File.read(Path.join(raycast(), "package.json")),
         {:ok, %{} = package} <- JSON.decode(body) do
      {:ok, package["version"] || "installed"}
    else
      _ -> :error
    end
  end

  @doc """
  The link that has Raycast import the extension's folder. Raycast asks first.
  The folder part of it isn't documented by Raycast, so it may stop working.
  """
  def import_link(folder \\ raycast()) do
    context = JSON.encode!(%{"path" => folder, "showOnboarding" => false})
    "raycast://extensions/raycast/developer/import-extension?launchContext=" <> URI.encode(context, &URI.char_unreserved?/1)
  end
end
