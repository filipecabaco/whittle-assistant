defmodule WhittleAssistant.DrawnTest do
  use ExUnit.Case, async: true
  alias WhittleAssistant.{Chat, Drawn}

  @prs JSON.encode!([
         %{
           "number" => 6,
           "title" => "Keep widgets small",
           "state" => "open",
           "url" => "https://example.com/6",
           "repository" => %{"name" => "apps", "nameWithOwner" => "me/apps"},
           "updatedAt" => "2026-12-22T10:00:00Z"
         },
         %{
           "number" => 5,
           "title" => "Run commands",
           "state" => "merged",
           "url" => "https://example.com/5",
           "repository" => %{"name" => "apps", "nameWithOwner" => "me/apps"},
           "updatedAt" => "2026-12-21T10:00:00Z"
         }
       ])

  test "words alone are asked about again, then drawn from what the command printed" do
    follow = Drawn.follow(widget: true)

    assert {:ask, again} = follow.("Found 2 PRs.", [@prs], false)
    assert again =~ "There was no kit block." and again =~ "Keep widgets small"

    assert {:done, said} = follow.("Found 2 PRs.", [@prs], true)
    assert {"Found 2 PRs.", [%{"type" => "card", "children" => [grid, table]}]} = Chat.split(said)
    assert %{"children" => [%{"props" => %{"value" => 1}}, _]} = grid
    assert %{"props" => %{"rows" => [%{"title" => "Keep widgets small", "repository" => "me/apps"} = row | _]}} = table
    # Its title leads there, so the address has no column.
    assert row["url"] == "https://example.com/6"
    refute Enum.any?(table["props"]["columns"], &(&1["key"] == "url"))
  end

  test "a tree the kit can't draw is named, and a good one is left alone" do
    follow = Drawn.follow(widget: true)

    assert {:ask, again} = follow.("Here.\n```kit\n[{\"type\":\"button\"}]\n```", [], false)
    assert again =~ "can't hold a button"
    assert follow.("Here.\n```kit\n[{\"type\":\"text\",\"props\":{\"text\":\"hi\"}}]\n```", [], false) == nil
  end

  test "a reply may use a component more than once, and still nothing to press" do
    stat = %{"type" => "stat", "props" => %{"label" => "a", "value" => 1}}
    assert WhittleAssistant.Kit.check_display([stat, stat]) == :ok
    assert {:error, _} = WhittleAssistant.Kit.check_display([stat, %{"type" => "button"}])
  end

  test "a chat reply with nothing fetched needn't draw, and words that aren't JSON make no table" do
    assert Drawn.follow().("Hello.", [], false) == nil
    # It read a file to answer. That isn't a list to draw.
    assert Drawn.follow().("It's decided in decide.ex.", ["defmodule Decide do\nend\n"], false) == nil
    assert {:ask, _} = Drawn.follow().("Found 2 PRs.", [@prs], false)
    assert {:ask, _} = Drawn.follow().("Here.\n```kit\n[{\"type\":\"button\"}]\n```", [], false)
    assert Drawn.follow(widget: true).("No.", ["command not found"], true) == nil
  end
end
