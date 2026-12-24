defmodule WhittleAssistant.LinksTest do
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn

  alias WhittleAssistant.{Links, Server}

  setup do
    test = self()

    Application.put_env(:whittle_assistant, :open, fn url ->
      send(test, {:opened, url})
      :ok
    end)

    on_exit(fn -> Application.delete_env(:whittle_assistant, :open) end)
  end

  test "a web address opens in the browser" do
    for url <- ["https://github.com/me/apps/pull/6", "http://localhost:4000/a?b=c#d"] do
      assert {:ok, %{}} = Links.open(url)
      assert_received {:opened, ^url}
    end
  end

  test "nothing else does" do
    for bad <- [
          "file:///Applications/Calculator.app",
          "javascript:alert(1)",
          "x-apple.systempreferences:",
          "/Applications",
          "-a Calculator",
          "https://",
          "https://github.com@elsewhere.com/",
          "https://example.com/a b",
          "https://example.com/" <> String.duplicate("a", 5000),
          nil,
          %{}
        ] do
      assert {:error, "Only web addresses open."} = Links.open(bad)
    end

    refute_received {:opened, _}
  end

  test "only the assistant's own pages can ask, with their key" do
    key = Server.prepare(4749, write: false)

    ask = fn headers ->
      conn = conn(:post, "/api/open", JSON.encode!(%{url: "https://example.com/"})) |> Map.merge(%{host: "127.0.0.1", port: 4749})

      headers
      |> Enum.reduce(put_req_header(conn, "content-type", "application/json"), fn {k, v}, c -> put_req_header(c, k, v) end)
      |> Server.call([])
    end

    assert ask.([]).status == 403
    assert ask.([{"origin", "https://elsewhere.com"}]).status == 403
    refute_received {:opened, _}

    assert ask.([{"x-assistant-key", key}]).status == 200
    assert_received {:opened, "https://example.com/"}
  end
end
