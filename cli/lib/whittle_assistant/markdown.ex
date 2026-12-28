defmodule WhittleAssistant.Markdown do
  @moduledoc """
  Reads Markdown, with MDEx, into what the page draws it from: a list of text and
  `%{"tag", "of"}`, with `"href"` for a link, `"align"` for a cell, `"start"` for a
  numbered list and `"checked"` for a task. It isn't HTML: the page makes each
  element itself, from the few it knows, and checks each link (`markdown` in
  `priv/kit/kit.js`). HTML in the Markdown is shown as it was written.
  """

  @extension [table: true, strikethrough: true, tasklist: true, autolink: true]

  @doc "What the page draws `text` from."
  def read(text) when is_binary(text) do
    %{nodes: nodes} = MDEx.parse_document!(text, extension: @extension)
    all(nodes)
  rescue
    # Read or not, what was said is shown.
    _ -> [text]
  end

  @doc "A reply, or a turn of a chat, with its words read too, if they're a large model's, which writes Markdown."
  def with_words(%{"reply" => %{} = reply} = turn), do: %{turn | "reply" => with_words(reply)}
  def with_words(%{"model" => "large", "text" => text} = reply) when is_binary(text), do: Map.put(reply, "words", read(text))
  def with_words(other), do: other

  defp all(nodes), do: Enum.flat_map(nodes, &List.wrap(one(&1)))

  defp one(%MDEx.Text{literal: text}), do: text
  defp one(%MDEx.Paragraph{nodes: nodes}), do: tag("p", nodes)
  # The page has a title of its own, so the first level is the second.
  defp one(%MDEx.Heading{level: level, nodes: nodes}), do: tag("h#{min(level + 1, 6)}", nodes)
  defp one(%MDEx.Strong{nodes: nodes}), do: tag("strong", nodes)
  defp one(%MDEx.Emph{nodes: nodes}), do: tag("em", nodes)
  defp one(%MDEx.Strikethrough{nodes: nodes}), do: tag("del", nodes)
  defp one(%MDEx.BlockQuote{nodes: nodes}), do: tag("blockquote", nodes)
  defp one(%MDEx.Code{literal: text}), do: %{"tag" => "code", "of" => [text]}
  defp one(%MDEx.CodeBlock{literal: text}), do: %{"tag" => "pre", "of" => [String.trim_trailing(text, "\n")]}
  defp one(%MDEx.ThematicBreak{}), do: %{"tag" => "hr", "of" => []}
  # A model's line breaks are meant.
  defp one(%break{}) when break in [MDEx.SoftBreak, MDEx.LineBreak], do: %{"tag" => "br", "of" => []}

  defp one(%MDEx.List{list_type: :ordered, start: start, tight: tight, nodes: nodes}),
    do: %{"tag" => "ol", "start" => start, "of" => items(nodes, tight)}

  defp one(%MDEx.List{tight: tight, nodes: nodes}), do: %{"tag" => "ul", "of" => items(nodes, tight)}

  defp one(%MDEx.Table{alignments: how, nodes: rows}) do
    {head, body} = Enum.split_with(rows, & &1.header)
    parts = for {name, [_ | _] = rows} <- [{"thead", head}, {"tbody", body}], do: %{"tag" => name, "of" => Enum.map(rows, &row(&1, how))}
    %{"tag" => "table", "of" => parts}
  end

  defp one(%MDEx.Link{url: url, nodes: nodes}), do: Map.put(tag("a", nodes), "href", url)
  # Nothing is fetched from elsewhere: a picture is a link to it.
  defp one(%MDEx.Image{url: url, nodes: []}), do: %{"tag" => "a", "href" => url, "of" => [url]}
  defp one(%MDEx.Image{url: url, nodes: nodes}), do: Map.put(tag("a", nodes), "href", url)
  defp one(%MDEx.HtmlBlock{literal: text}), do: %{"tag" => "p", "of" => [String.trim_trailing(text, "\n")]}
  # Anything else as what's in it, so nothing said is lost.
  defp one(%{nodes: [_ | _] = nodes}), do: all(nodes)
  defp one(%{literal: text}) when is_binary(text), do: text
  defp one(_), do: []

  defp tag(name, nodes), do: %{"tag" => name, "of" => all(nodes)}

  defp items(nodes, tight) do
    for item <- nodes do
      # With no empty lines between them, items aren't paragraphs.
      of =
        Enum.flat_map(item.nodes, fn node ->
          if tight and is_struct(node, MDEx.Paragraph), do: all(node.nodes), else: List.wrap(one(node))
        end)

      li = %{"tag" => "li", "of" => of}
      if is_struct(item, MDEx.TaskItem), do: Map.put(li, "checked", item.checked), else: li
    end
  end

  defp row(%{header: header, nodes: cells}, how) do
    of =
      for {cell, i} <- Enum.with_index(cells) do
        made = tag(if(header, do: "th", else: "td"), cell.nodes)

        with align when align in [:left, :center, :right] <- Enum.at(how, i),
             do: Map.put(made, "align", to_string(align)),
             else: (_ -> made)
      end

    %{"tag" => "tr", "of" => of}
  end
end
