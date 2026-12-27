defmodule WhittleAssistantApp do
  @moduledoc """
  The backend of the Whittle Assistant desktop app. The window (src-tauri) starts
  it and shows what it serves: the same assistant as `whittle-assistant serve`,
  from `WhittleAssistant.Server`.

  It serves on the window's port, which the window gives it as `PORT`, and on
  4749, where Raycast and the CLI look for it. When `whittle-assistant serve`
  already has 4749, the app serves its window's port only.

  `ExTauri.ShutdownManager` stops it when the window goes.
  """

  use Application

  @impl true
  def start(_type, _args) do
    children = [ExTauri.ShutdownManager, WhittleAssistantApp.Serve]
    Supervisor.start_link(children, strategy: :one_for_one, name: WhittleAssistantApp.Supervisor)
  end

  @doc "The window's port: `PORT` from the window, or the configured one when there's none."
  def window_port do
    case Integer.parse(System.get_env("PORT", "")) do
      {port, ""} when port in 1..65_535 -> port
      _ -> Application.get_env(:ex_tauri, :port, 4750)
    end
  end
end

defmodule WhittleAssistantApp.Serve do
  @moduledoc false
  # Holds the server. Bandit's listeners are linked to this process, so if one
  # stops, this stops and the supervisor starts both again, with a new key.

  use GenServer

  alias WhittleAssistant.Server

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  # Server.start skips a port that's taken (4749, when whittle-assistant serve
  # has it), and writes the key file only when it has 4749, so serve's key stays.
  @impl true
  def init(nil) do
    ports = Enum.uniq([WhittleAssistantApp.window_port(), Server.port()])

    case Server.start(ports, nil) do
      {:ok, _} -> {:ok, ports}
      {:error, why} -> {:stop, "ports #{Enum.join(ports, " and ")} can't be served on (#{why})"}
    end
  end
end
