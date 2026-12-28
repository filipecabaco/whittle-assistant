defmodule WhittleAssistant.Route do
  @moduledoc """
  Finds the model for an app when Whittle's own sorting doesn't, by asking the
  large model. Whittle sorts a request by comparing it with short ones each
  model takes, such as "my linear issues", so a long description of an app
  ("a Linear counter with the tasks assigned to me that aren't done") finds
  none. The large model reads the description and the small models, each with
  a request it takes (`whittle list --json`), and says which model and what short request to send it.

  Nothing is taken on its word: the request is run on that model once, as the
  app would, and only kept if the model takes it. When it doesn't, what the
  model said (often the commands it does have) goes back to the large model
  once. When no small model can do it, the app is built on the large model.
  """

  alias WhittleAssistant.{Large, Whittle}

  @tries 2

  @doc """
  `{:ok, model, request, note}` for a small model that takes it (note: what it said if it
  can't run yet, such as Linear not being connected); `{:ok, "large", request, nil}`
  when none does and the large model should answer; or `{:error, why}`.
  """
  def find(description) do
    with {:ok, listed} <- Whittle.run(["list", "--json"]) do
      # A tool of Whittle's own, or a draft, isn't asked for by an app. Nor is a chain: it's found by its words.
      models =
        for %{"kind" => kind} = m when kind in ["cli", "text", "command", "writer"] <- listed,
            m["draft"] != true,
            do: %{name: m["name"], about: m["about"], hint: m["example"]}

      attempt(description, models, nil, @tries)
    end
  end

  defp attempt(_, _, said, 0), do: {:error, "The large model couldn't find a small model that takes it. The last one said: #{said}"}

  defp attempt(description, models, said, tries) do
    case Large.ask(prompt(description, models, said)) do
      {:error, why} ->
        {:error,
         "No small model takes that as it's worded, and Whittle's large model couldn't be asked to find one (#{why}). " <>
           "Add a large model with whittle large add, name one with --model, or teach one with whittle retro."}

      {:ok, text} ->
        case choice(text, models) do
          {:ok, :large} ->
            {:ok, "large", description, nil}

          {:ok, {model, request}} ->
            case Whittle.run(["run", "--json", "--model", model, "--", request]) do
              {:ok, _} ->
                {:ok, model, request, nil}

              {:error, why} ->
                if turned_down?(why),
                  do: attempt(description, models, "#{model}, asked \"#{request}\", said: #{why}", tries - 1),
                  else: {:ok, model, request, why}
            end

          {:error, why} ->
            attempt(description, models, why, tries - 1)
        end
    end
  end

  # The model didn't take the request, as opposed to taking it and not being able to run
  # yet (not connected, offline), which is kept, with what it said, for whoever made the app.
  defp turned_down?(why), do: why =~ ~r/no command for|can show or do|isn't right for|not right for|doesn't take|didn't understand/i

  @doc false
  def prompt(description, models, said) do
    listed = Enum.map_join(models, "\n", fn m -> "- #{m.name}: #{m.about}#{if m.hint, do: ". Takes requests such as: \"#{m.hint}\""}" end)

    """
    Someone wants a small app on their Mac: "#{description}"

    The app gets its data by sending one short request to one of these helpers:
    #{listed}

    Pick the helper that gets the data the app needs, and write the request to send it: a few words, worded like that helper's example, as a person would type them. Leave out how the app should look; only say what to get.
    #{if said, do: "\nThe last try didn't work. #{said}\nPick again, using what it said.\n"}
    Reply with JSON only, nothing else: {"model": "NAME", "request": "REQUEST"}
    If no helper can get it, reply: {"model": null}
    """
  end

  @doc false
  # The first JSON object in what the large model wrote, as {model, request}, or :large for none.
  def choice(text, models) do
    names = Enum.map(models, & &1.name)

    with [json] <- Regex.run(~r/\{.*\}/s, text),
         {:ok, %{} = picked} <- JSON.decode(json) do
      case picked do
        %{"model" => nil} -> {:ok, :large}
        %{"model" => model, "request" => request} when is_binary(request) and request != "" -> known(model, request, names)
        _ -> {:error, "The large model didn't say which model to ask."}
      end
    else
      _ -> {:error, "The large model didn't answer with a model and a request."}
    end
  end

  defp known(model, request, names) do
    if model in names,
      do: {:ok, {model, String.trim(request)}},
      else: {:error, "The large model picked #{inspect(model)}, which isn't one of Whittle's models."}
  end
end
