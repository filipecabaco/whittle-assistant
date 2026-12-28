defmodule WhittleAssistant.RouteTest do
  use ExUnit.Case, async: false

  alias WhittleAssistant.{Widgets, Route}

  @models [
    %{name: "linear", about: "Linear issues, projects and cycles", hint: "my linear issues"},
    %{name: "docker", about: "Docker containers", hint: "what containers are up"}
  ]

  @listed [
    %{name: "linear", kind: "cli", about: "Linear issues, projects and cycles", example: "my linear issues"},
    %{name: "docker", kind: "cli", about: "Docker containers"},
    %{name: "leak-guard", kind: "tool", about: "Finds secrets"}
  ]

  @described "Linear counter with all the tasks assigned to me and their state if they are not done, cancelled, duplicated, etc"

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-route-#{System.unique_integer([:positive])}")
    System.put_env("WHITTLE_WIDGETS_HOME", home)
    test = self()

    # Whittle sorts nothing long to a model; linear takes only its own words.
    Application.put_env(:whittle_assistant, :exec, fn args, _ ->
      send(test, {:whittle, args})

      case args do
        ["list", "--json"] ->
          {JSON.encode!(@listed), 0}

        ["run", "--why", "--json" | _] ->
          {~s({"model":null,"why":"No small model does that.","needs":"large"}), 0}

        ["run", "--json", "--model", "linear", "--", "my linear issues"] ->
          {~s({"status":"done","model":"linear","view":null}), 0}

        ["run", "--json", "--model", "linear" | _] ->
          {"The linear model has no command for that. It can show or do: mine, working, done.", 1}

        ["run", "--json" | _] ->
          {~s({"status":"done","view":null}), 0}
      end
    end)

    on_exit(fn ->
      File.rm_rf!(home)
      System.delete_env("WHITTLE_WIDGETS_HOME")
      Application.delete_env(:whittle_assistant, :exec)
      Application.put_env(:whittle_assistant, :large, fn _, _ -> {:error, "There's no large model in tests."} end)
    end)
  end

  # The large model answers each prompt in turn with the next reply given.
  defp large(replies) do
    test = self()
    {:ok, agent} = Agent.start_link(fn -> replies end)

    Application.put_env(:whittle_assistant, :large, fn
      :ask, {prompt, _} ->
        send(test, {:large, prompt})
        Agent.get_and_update(agent, fn [next | rest] -> {{:ok, next}, rest} end)
    end)
  end

  test "a description Whittle can't sort goes to the model the large model picks, with a short request it takes" do
    large([~s({"model": "linear", "request": "my linear issues"})])

    assert {:ok, app} = Widgets.make(@described, name: "linear-tracker", plain: true)
    assert app["model"] == "linear"
    assert app["block"] == "board"
    assert app["request"] == "my linear issues"
    assert app["described"] == @described

    assert_received {:large, prompt}
    assert prompt =~ @described

    assert prompt =~
             ~s(- linear: Linear issues, projects and cycles. Takes requests such as: "my linear issues"\n- docker: Docker containers\n)

    refute prompt =~ "leak-guard"
  end

  test "when the model turns the request down, what it said goes back to the large model once" do
    large([
      ~s({"model": "linear", "request": "linear tasks not done"}),
      ~s(```json\n{"model": "linear", "request": "my linear issues"}\n```)
    ])

    assert {:ok, %{"request" => "my linear issues"}} = Widgets.make(@described, plain: true)
    assert_received {:large, _first}
    assert_received {:large, second}
    assert second =~ "It can show or do: mine, working, done."
  end

  test "a model that takes it but can't run yet is kept, with what it said" do
    Application.put_env(:whittle_assistant, :exec, fn
      ["list", "--json"], _ -> {~s([{"name":"linear","kind":"cli"}]), 0}
      ["run", "--why", "--json" | _], _ -> {~s({"model":null,"why":"No small model does that."}), 0}
      ["run", "--json" | _], _ -> {"Linear isn't connected. Connect it with: whittle connect linear", 1}
    end)

    large([~s({"model": "linear", "request": "my linear issues"})])

    assert {:ok, app} = Widgets.make(@described)
    assert app["model"] == "linear"
    assert app["note"] =~ "whittle connect linear"
  end

  test "it gives up after two tries, saying what the model said" do
    large([~s({"model": "linear", "request": "a"}), ~s({"model": "linear", "request": "b"})])

    assert {:error, why} = Widgets.make(@described)
    assert why =~ "couldn't find a small model"
    assert Widgets.list() == []
  end

  test "a model that isn't Whittle's counts as a miss, not an answer" do
    assert {:error, _} = Route.choice(~s({"model": "jira", "request": "x"}), @models)
    assert {:error, _} = Route.choice("I think linear would do", @models)
    assert {:ok, {"linear", "mine"}} = Route.choice(~s(Sure: {"model": "linear", "request": " mine "}), @models)
    assert {:ok, :large} = Route.choice(~s({"model": null}), @models)
  end

  test "when no small model can, the app is built on the large model, which answers what's typed" do
    large([~s({"model": null}), "Roses are red."])

    assert {:ok, app} = Widgets.make("write me a poem about my day")
    assert app["model"] == "large"
    assert app["block"] == "ask"
    refute app["described"]

    assert {:ok, %{"model" => "large", "answer" => "Roses are red."}} = Widgets.run(app, %{"input" => "rainy, then sunny"})
    assert_received {:large, _routing}
    assert_received {:large, "write me a poem about my day\n\nrainy, then sunny"}

    assert {:error, "Type something first."} = Widgets.run(app, %{"input" => "  "})
  end

  test "--model large builds on the large model without asking which" do
    large(["unused"])

    assert {:ok, %{"model" => "large", "kind" => "large"}} = Widgets.make("summarise what I paste", model: "large", as: "paste")
    refute_received {:large, _}
  end
end
