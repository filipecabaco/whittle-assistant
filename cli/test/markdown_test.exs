defmodule WhittleAssistant.MarkdownTest do
  use ExUnit.Case, async: true
  alias WhittleAssistant.Markdown

  defp t(name, of, more \\ %{}), do: Map.merge(%{"tag" => name, "of" => of}, more)

  test "a table is read as one, with what's in its cells" do
    said = "| Was | Now |\n|---|:-:|\n| Emoji: `strip` | A **grid**, 8 per row |"

    assert Markdown.read(said) == [
             t("table", [
               t("thead", [t("tr", [t("th", ["Was"]), t("th", ["Now"], %{"align" => "center"})])]),
               t("tbody", [
                 t("tr", [
                   t("td", ["Emoji: ", t("code", ["strip"])]),
                   t("td", ["A ", t("strong", ["grid"]), ", 8 per row"], %{"align" => "center"})
                 ])
               ])
             ])
           ]
  end

  test "lists go inside lists, start where they say, and have tasks" do
    assert Markdown.read("3. one\n   - two\n   - [x] three\n4. four") == [
             t(
               "ol",
               [
                 t("li", ["one", t("ul", [t("li", ["two"]), t("li", ["three"], %{"checked" => true})])]),
                 t("li", ["four"])
               ],
               %{"start" => 3}
             )
           ]
  end

  test "headings, quotes, code and line breaks" do
    assert Markdown.read("# Big\n\n> said\n\n```sh\nls  |  wc\n```\n\none\ntwo ~~three~~\n\n---") == [
             t("h2", ["Big"]),
             t("blockquote", [t("p", ["said"])]),
             t("pre", ["ls  |  wc"]),
             t("p", ["one", t("br", []), "two ", t("del", ["three"])]),
             t("hr", [])
           ]
  end

  test "HTML is shown as it was written, and a picture is a link" do
    assert Markdown.read("<script>alert(1)</script>") == [t("p", ["<script>alert(1)</script>"])]
    assert Markdown.read("a <b onclick=x>c</b>") == [t("p", ["a ", "<b onclick=x>", "c", "</b>"])]
    assert Markdown.read("![a cat](https://example.com/c.png)") == [t("p", [t("a", ["a cat"], %{"href" => "https://example.com/c.png"})])]
  end

  test "nothing that's said is lost, and what isn't finished is shown too" do
    for said <- ["", "| a |", "**open", "```\ncode", "[a](", "a\\*b", "&amp; & <", String.duplicate(">", 200) <> " deep"] do
      assert is_list(Markdown.read(said)), said
      assert {:ok, _} = said |> Markdown.read() |> JSON.encode!() |> JSON.decode()
    end

    assert Markdown.read("```\ncode") == [t("pre", ["code"])]
  end

  test "only a large model's words are read" do
    turn = %{"who" => "whittle", "reply" => %{"model" => "large", "text" => "**a**"}}
    assert %{"reply" => %{"words" => [%{"tag" => "p"}], "text" => "**a**"}} = Markdown.with_words(turn)
    small = %{"who" => "whittle", "reply" => %{"model" => "jq", "text" => "**a**"}}
    assert Markdown.with_words(small) == small
    assert Markdown.with_words(%{"who" => "you", "reply" => "**a**"}) == %{"who" => "you", "reply" => "**a**"}
  end
end
