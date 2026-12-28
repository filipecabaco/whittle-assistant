defmodule WhittleAssistant.SlashTest do
  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test

  alias WhittleAssistant.{Chat, Server}

  @listed [
    %{name: "docker", about: "Docker containers", hint: "what's up", kind: "model"},
    %{name: "large", about: "The large model", hint: nil, kind: "large"}
  ]

  setup do
    me = self()
    was = for key <- [:large, :exec], do: {key, Application.get_env(:whittle_assistant, key)}

    Application.put_env(:whittle_assistant, :large, fn
      :ask, {_, opts} ->
        send(me, {:large, opts})
        {:ok, "An answer."}

      :models, nil ->
        {:ok, @listed}

      :commands, opts ->
        send(me, {:commands, opts})
        {:ok, @listed ++ [%{name: "notes", about: "Release notes", hint: nil, kind: "skill"}]}

      :sees, nil ->
        {:ok, false}
    end)

    Application.put_env(:whittle_assistant, :exec, fn args, _ ->
      send(me, {:whittle, args})

      if "--why" in args,
        do: {~s({"model":null,"why":"No small model does that."}), 0},
        else: {~s({"status":"done","model":"docker","view":null}), 0}
    end)

    on_exit(fn ->
      for {key, value} <- was,
          do: if(value, do: Application.put_env(:whittle_assistant, key, value), else: Application.delete_env(:whittle_assistant, key))
    end)
  end

  test "a model named after a / is asked, and nothing else decides" do
    assert {:ok, %{"model" => "docker", "request" => "which are running"}} = Chat.say("/docker which are running", [], nil)
    assert_received {:whittle, ["run", "--json", "--model", "docker", "--", "which are running"]}
    refute_received {:whittle, _}
    refute_received {:large, _}
    assert {:error, "Say what you want after /docker."} = Chat.say("/docker", [], nil)
    assert {:error, "Say what you want after /large."} = Chat.say("/large", [], nil)
  end

  test "a skill, or the large model, is asked for as Whittle takes it" do
    for {typed, named, words} <- [
          {"/notes for the last version", "/notes ", "for the last version"},
          {"/kit:notes tidy", "/kit:notes ", "tidy"},
          {"/notes", "/notes ", "Use the notes skill."},
          {"/large why is that", "/large ", "why is that"},
          {"/large:glimmer why", "/large:glimmer ", "why"}
        ] do
      assert {:ok, %{"model" => "large", "request" => ^words}} = Chat.say(typed, [], nil)
      assert_received {:large, opts}
      assert opts[:named] == named and opts[:words] == words
    end

    refute_received {:whittle, _}
  end

  test "a path isn't a name" do
    assert {:ok, %{"model" => "large"}} = Chat.say("/etc/hosts what is it for", [], nil)
    assert_received {:large, opts}
    assert opts[:named] == nil and opts[:words] == "/etc/hosts what is it for"
  end

  test "the page is given the models and skills, with its key only" do
    key = Server.prepare(4749)
    ask = &(conn(:get, "/api/commands") |> Map.merge(%{host: "127.0.0.1", port: 4749}) |> &1.() |> Server.call(Server.init([])))
    assert ask.(& &1).status in 400..499
    assert %{"commands" => listed} = JSON.decode!(ask.(&put_req_header(&1, "x-assistant-key", key)).resp_body)
    assert [%{"kind" => "model"}, %{"kind" => "large"}, %{"name" => "notes", "kind" => "skill"}] = listed
    assert_received {:commands, []}
  end

  test "each of the page's own commands leads to a tab there is" do
    js = File.read!("priv/kit/assistant.js")
    tabs = Regex.scan(~r/settingsAt\("([a-z]+)"\)/, js, capture: :all_but_first) |> List.flatten()
    page = File.read!("lib/whittle_assistant/page.ex")
    assert length(tabs) > 5
    for tab <- tabs, do: assert(page =~ ~r/^    #{tab}: "/m)
  end
end
