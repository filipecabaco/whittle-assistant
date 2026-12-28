defmodule WhittleAssistant.Look do
  @moduledoc """
  Shows the large model what a widget looks like, so it can put right what only
  shows once it's drawn: something cut off, squashed or empty.

  The page draws the widget off screen, at the size it has on its panel and with
  what it shows now, and sends a picture back (`photograph` in `assistant/cards.js`).
  The process doing the work waits here for it. It's only done when a page that
  can draw is asking and the large model sees images
  (`WhittleAssistant.Large.sees?/0`); otherwise, or when no picture comes in
  time, the widget is changed without one. The picture goes to the large model
  and isn't kept.
  """

  alias WhittleAssistant.{Large, Panel}

  @wait 10_000
  # A picture, as base64, at most. A widget at twice its size is well under it.
  @most 2_800_000

  # Held by an Agent, as the request that waits and the one that brings the picture are different processes.
  defp store do
    case Agent.start(fn -> %{} end, name: __MODULE__) do
      {:ok, pid} -> pid
      {:error, {:already_started, pid}} -> pid
    end
  end

  @doc """
  What takes pictures of `widget`: a function from a view and the result it
  shows to `%{png: base64, tall: px, fits: px}` or nil. Nil itself when there's no page to
  draw it (`opts[:draws]`) or the large model can't see.
  """
  def camera(widget, opts) do
    if opts[:draws] && Large.sees?() do
      widget = Map.merge(Map.take(widget, ~w(name title model)), Map.new(Panel.size_of(widget["name"])))
      fn view, result -> take(%{"widget" => widget, "view" => view, "result" => result}) end
    end
  end

  @doc "Asks the page for a picture and waits for it."
  def take(what, timeout \\ @wait) do
    id = Base.url_encode64(:crypto.strong_rand_bytes(9))
    me = self()
    Agent.update(store(), &Map.put(&1, id, {me, what}))

    try do
      receive do
        {:picture, ^id, picture} -> picture
      after
        timeout -> nil
      end
    after
      Agent.update(store(), &Map.delete(&1, id))
    end
  end

  @doc "What's waiting to be drawn, for the page."
  def list do
    for {id, {pid, what}} <- Agent.get(store(), & &1), Process.alive?(pid), do: Map.put(what, "id", id)
  end

  @doc "The page's picture, or that it couldn't take one, for who's waiting."
  def bring(id, given) do
    case Agent.get(store(), & &1[id]) do
      {pid, _} ->
        send(pid, {:picture, id, picture(given)})
        {:ok, %{}}

      nil ->
        {:error, "That isn't waiting any more."}
    end
  end

  # Only a PNG, by its first bytes.
  defp picture(%{"png" => "data:image/png;base64," <> png} = given) when byte_size(png) <= @most do
    with {:ok, <<0x89, "PNG", _::binary>>} <- Base.decode64(png) do
      %{png: png, tall: number(given["tall"]), fits: number(given["fits"])}
    else
      _ -> nil
    end
  end

  defp picture(_), do: nil

  defp number(n) when is_number(n), do: round(n)
  defp number(_), do: 0

  @doc "What's said of a picture of the widget as it is, before it's changed."
  def before(nil), do: ""
  def before(picture), do: "\nThe picture is the widget as it looks on its panel now.#{cut(picture)}\n"

  @doc """
  Has the large model look at what it drew. Given `photo`, which takes a
  picture of a tree, and `drawn`, which finds the tree in what it said, this is a `follow:` for `WhittleAssistant.Large.ask/2`: once
  there's a tree, it's sent a picture of it, and answers that it's good or with
  the whole thing again. If what it sends then can't be drawn, what it drew
  first is kept. `follow` is what else is followed, and goes first.
  """
  def follow(follow, nil, _), do: follow

  def follow(follow, photo, drawn) do
    fn said, outputs, last? ->
      with nil <- follow.(said, outputs, last?),
           false <- last?,
           {:ok, tree} <- drawn.(said),
           %{} = picture <- photo.(tree) do
        settled = fn again, _, _ -> if match?({:ok, _}, drawn.(again)), do: nil, else: {:done, said} end
        {:ask, check(picture), picture: picture.png, follow: settled}
      else
        {what, _} = wanted when what in [:ask, :done] -> wanted
        _ -> nil
      end
    end
  end

  defp check(picture) do
    """
    The picture is what you just drew, on its panel at its real size.#{cut(picture)}
    Check that it shows what was asked for, and that nothing is cut off, squashed, overlapping, empty or repeated.
    If it's right, reply with only the word good. If it isn't, put it right and reply with the whole thing again, in the same form as before.
    """
  end

  defp cut(%{tall: tall, fits: fits}) when fits > 0 and tall > fits + 4,
    do: " What's in it is #{tall}px tall and #{fits}px fits, so the rest is out of sight until it's scrolled to."

  defp cut(_), do: ""
end
