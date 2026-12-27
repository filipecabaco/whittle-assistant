defmodule WhittleAssistant.Wishes do
  @moduledoc """
  What a request for a widget says besides what to show: how to draw it, how
  often to run it and how big it is, such as "my battery as a gauge, every
  minute, small". Read here, with no model, for two reasons: the small models
  are asked only for what to show, in the few words they know, and changing
  only one of these doesn't wait for the large model.

  Only the end of a request is read, as "as a table" or "every minute" in the
  middle is more likely part of what's asked for.
  """

  @every "every\\s+(?:\\d+\\s*|(?:one|two|three|four|five|six|ten|fifteen|thirty)\\s+)?(?:seconds?|secs?|minutes?|mins?|hours?)|every\\s+half\\s+(?:an\\s+)?hour|hourly"

  # Each look, and what people call it. The first that fits is taken, so the longer names come first.
  @looks [
    {"parts", "pie(?:\\s+chart)?|donut(?:\\s+chart)?|doughnut(?:\\s+chart)?|stacked\\s+bar(?:\\s+chart)?|parts"},
    {"rank", "ranked\\s+(?:bars?|list)|ranking|horizontal\\s+bars?(?:\\s+chart)?|bar\\s+(?:chart|graph)s?|bars|chart|graph"},
    {"line", "line\\s+(?:chart|graph)s?"},
    {"area", "area\\s+(?:chart|graph)s?"},
    {"progress", "progress\\s+bars?|meters?"},
    {"gauge", "gauges?|dials?"},
    {"stats", "stats?|big\\s+numbers?|numbers?|figures"},
    {"kanban", "kanban(?:\\s+board)?|columns\\s+by\\s+(?:state|status)"},
    {"timeline", "timeline"},
    {"heatmap", "heat\\s?map"},
    {"tags", "tags|badges|chips"},
    {"table", "table"},
    {"list", "list"}
  ]
  @look Enum.map_join(@looks, "|", &elem(&1, 1))

  @size_words "small|medium|wide|tall|large|big|narrow|compact|full\\s+width"
  @size "(?:#{@size_words})|\\d\\s*(?:x|by|×)\\s*\\d"

  # "It should", "can you", "make it", before how often.
  @should "(?:(?:can|could|would)\\s+you\\s+(?:please\\s+)?)?(?:(?:it|this|that)\\s+(?:should|must|has\\s+to|needs?\\s+to)\\s+(?:be\\s+)?|(?:make|have|let|set)\\s+(?:it|this|that)\\s+(?:to\\s+)?)?"

  # An "every minute" that says when something happens, not how often to look.
  @happens ~r/\b(?:runs?|running|happens?|repeats?|repeating|fires?|scheduled|starts?|that|which|due|sent)\s*$/i

  @doc "The words for a size that may come before \"widget\", as a pattern."
  def size_words, do: @size_words

  @doc "The words for a look, as a pattern."
  def look_words, do: @look

  @doc """
  `{what, wishes}`: what to show, and `:look`, `:every` (seconds) and `:size`
  (`%{"columns", "rows"}`, either nil), those that were said.
  """
  def read(text) do
    text = text |> to_string() |> String.trim() |> String.trim_trailing(".")
    read(text, [])
  end

  defp read(text, wishes) do
    case Enum.find_value([:look, :every, :size], &take(&1, text, wishes)) do
      nil -> {text, wishes}
      {rest, wish} -> read(rest, [wish | wishes])
    end
  end

  # One wish off the end, unless it's been said or nothing would be left to show.
  defp take(kind, text, wishes) do
    with false <- Keyword.has_key?(wishes, kind),
         [all, said] <- Regex.run(ending(kind), text),
         rest = text |> String.slice(0, String.length(text) - String.length(all)) |> String.trim() |> String.trim_trailing(","),
         true <- rest != "",
         false <- kind == :every and Regex.match?(@happens, rest),
         {:ok, value} <- value(kind, said) do
      {rest, {kind, value}}
    else
      _ -> nil
    end
  end

  defp ending(:look), do: ~r/[,;]?\s+(?:(?:shown|drawn|displayed)\s+)?(?:as\s+(?:an?\s+)?|in\s+an?\s+)(#{@look})$/i

  defp ending(:every),
    do: ~r/(?:[,;]|\s)\s*(?:and\s+)?(?:(?:refresh|update|check)(?:ed|ing|es|s)?\s+(?:it\s+)?)?(#{@every})$/i

  # "Wide" on its own may be part of what's asked for, so it needs its comma.
  defp ending(:size), do: ~r/(?:[,;]\s*(?:and\s+)?(?:make\s+it\s+)?|\s+sized\s+)(#{@size})$/i

  @doc """
  The one thing a change to a widget asks for, when it's only that: `{:look,
  look}`, `{:every, words}` or `{:size, words}`; nil for anything else.
  """
  def only(text) do
    text = text |> to_string() |> String.trim() |> String.trim_trailing(".")
    please = "(?:please\\s+)?"
    it = "(?:it|this|that|them)"

    cond do
      said =
          whole(
            ~r/^#{please}(?:(?:show|draw|display|make|turn|change)\s+(?:#{it}\s+)?)?(?:(?:as|into|in|to)\s+)?(?:an?\s+)?(#{@look})$/i,
            text
          ) ->
        {:look, look(said)}

      said =
          whole(
            ~r/^#{please}#{@should}(?:auto(?:matically)?[\s-]*)?(?:(?:refresh|update|reload|check|run)(?:e?d|ing|es|s)?\s+(?:#{it}\s+)?(?:itself\s+|automatically\s+|again\s+)?)?(#{@every})\??$/i,
            text
          ) ->
        {:every, said}

      text =~
          ~r/^#{please}(?:(?:stop|don't|never)\s+(?:auto[\s-]*)?(?:refresh|updat)\w*(?:\s+(?:#{it}|itself))?|(?:refresh\s+(?:#{it}\s+)?)?only\s+when\s+(?:i\s+ask|asked))$/i ->
        {:every, "never"}

      said = whole(~r/^#{please}(?:make\s+#{it}\s+)?((?:#{@size})|smaller|wider|taller|bigger|larger|shorter|narrower)$/i, text) ->
        {:size, said}

      true ->
        nil
    end
  end

  defp whole(re, text), do: with([_, said] <- Regex.run(re, text), do: said, else: (_ -> nil))

  @doc "The look some words name, such as rank for \"bar chart\", or nil."
  def look(words) when is_binary(words) do
    words = words |> String.trim() |> String.replace(~r/^(?:an?|the)\s+/i, "")
    Enum.find_value(@looks, fn {look, names} -> if Regex.match?(~r/^(?:#{names})$/i, words), do: look end)
  end

  def look(_), do: nil

  defp value(:look, said), do: {:ok, look(said)}
  defp value(:every, said), do: WhittleAssistant.Ops.often(said)
  defp value(:size, said), do: WhittleAssistant.Ops.sized(said)
end
