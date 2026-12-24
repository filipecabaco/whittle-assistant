defmodule WhittleAssistant.Links do
  @moduledoc """
  Opens a web address in the person's browser, when they click a link in an
  answer. The Mac app's window shows only the assistant's own pages, so it asks
  the server to. A browser opens its own links.

  An address can come from anything a model read, so only `http` and `https`
  ones with a host are opened, and none that hides its host behind a name and `@`.
  """

  @doc "Opens `url`: `{:ok, %{}}` or `{:error, why}`."
  def open(url) do
    with {:ok, url} <- check(url) do
      case opener().(url) do
        :ok -> {:ok, %{}}
        _ -> {:error, "The browser couldn't be opened."}
      end
    end
  end

  defp check(url) when is_binary(url) and byte_size(url) <= 4096 do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host, userinfo: nil}} when scheme in ["http", "https"] and host not in [nil, ""] -> {:ok, url}
      _ -> refuse()
    end
  end

  defp check(_), do: refuse()

  defp refuse, do: {:error, "Only web addresses open."}

  # Tests swap it with `config :whittle_assistant, :open`.
  defp opener, do: Application.get_env(:whittle_assistant, :open, &browser/1)

  defp browser(url) do
    case System.cmd("/usr/bin/open", [url], stderr_to_stdout: true) do
      {_, 0} -> :ok
      _ -> :error
    end
  end
end
