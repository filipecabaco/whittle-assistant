defmodule WhittleAssistant.Panel do
  @moduledoc """
  Panels: named sets of widgets, such as "My Machine", "Docker" and "Work". Each
  keeps its widgets in order, each one's size and which are hidden. They're one
  small JSON file, `panel.json`, beside the widgets:

      {"panels": [
        {"id": "main", "name": "Main", "widgets": ["battery"], "sizes": {}, "hidden": []},
        {"id": "docker", "name": "Docker", "widgets": ["containers"], "sizes": {"containers": "6x2"}, "hidden": []}
      ]}

  A widget that's on no panel shows on the first one, so a widget made anywhere
  (the chat, the command, Raycast) lands somewhere, and one that's gone is left
  out. There's always at least one panel. The file from before panels had names,
  `{"order", "sizes", "hidden"}`, is read as the first panel, "Main".

  A panel is a grid of 6 columns, in rows of one height. A widget's size is
  how many of each it takes, written `"COLUMNSxROWS"`: 1 to 6 columns, 1 to 3
  rows. A name stands for a size: small is 2x1, medium 3x1, wide 6x1, tall 3x2
  and large 6x2. A widget without one is medium.
  """

  alias WhittleAssistant.{Projects, Widgets}

  @columns 6
  @rows 3
  @named [{"small", "2x1"}, {"medium", "3x1"}, {"wide", "6x1"}, {"tall", "3x2"}, {"large", "6x2"}]
  @first %{"id" => "main", "name" => "Main", "widgets" => [], "sizes" => %{}, "hidden" => [], "project" => nil}

  @doc "The sizes that have names, and how many columns and rows a panel has."
  def sizes, do: %{"named" => Map.new(@named), "columns" => @columns, "rows" => @rows}

  @doc """
  A size made whole, `"COLUMNSxROWS"`, from that, a name such as `"wide"`, or
  `%{"columns" => 3, "rows" => 2}`.
  """
  def size(%{"columns" => c, "rows" => r}), do: size("#{c}x#{r}")

  def size(text) when is_binary(text) do
    text = text |> String.trim() |> String.downcase()
    text = List.keyfind(@named, text, 0, {text, text}) |> elem(1)

    with [c, r] <- String.split(text, "x"),
         {c, ""} <- Integer.parse(c),
         {r, ""} <- Integer.parse(r),
         true <- c in 1..@columns and r in 1..@rows do
      {:ok, "#{c}x#{r}"}
    else
      _ -> :error
    end
  end

  def size(_), do: :error

  @doc "How many columns and rows a size takes."
  def span(size), do: size |> String.split("x") |> Enum.map(&String.to_integer/1) |> List.to_tuple()

  def path, do: Path.join(WhittleAssistant.home(), "panel.json")

  @doc "Every panel, in order, each with the widgets on it. A widget on no panel is on the first."
  def all, do: all(Widgets.list())

  # The widgets' files are read once for each call that needs them: a page shows
  # a panel, its widgets and the list of panels from the same read.
  defp all(widgets) do
    panels = stored()
    names = Enum.map(widgets, & &1["name"])
    placed = panels |> Enum.flat_map(& &1["widgets"]) |> MapSet.new()
    loose = Enum.reject(names, &MapSet.member?(placed, &1))
    known = MapSet.new(names)

    panels
    |> Enum.map(fn p -> Map.update!(p, "widgets", fn ws -> Enum.filter(ws, &MapSet.member?(known, &1)) end) end)
    |> List.update_at(0, &Map.update!(&1, "widgets", fn ws -> ws ++ loose end))
  end

  @doc "The panels, for a list: id, name, how many widgets show on each, and the project it's in, if any."
  def list, do: listed(all())

  defp listed(panels),
    do: for(p <- panels, do: Map.merge(Map.take(p, ~w(id name project)), %{"count" => length(p["widgets"] -- p["hidden"])}))

  @doc "One panel, by its id. With no id, the first."
  def get(id \\ nil), do: pick(all(), id)

  defp pick(panels, nil), do: {:ok, hd(panels)}

  defp pick(panels, id) do
    case Enum.find(panels, &(&1["id"] == id)) do
      nil -> {:error, "There's no panel called #{inspect(id)}. See them: whittle-assistant panel"}
      panel -> {:ok, panel}
    end
  end

  @doc """
  The widgets on a panel, in order, each with its `"size"`. Hidden ones are left
  out unless `hidden: true`, when they come last with `"hidden" => true`.
  """
  def layout(id \\ nil, opts \\ []) do
    widgets = Widgets.list()

    case pick(all(widgets), id) do
      {:ok, panel} -> laid(panel, widgets, opts[:hidden])
      _ -> []
    end
  end

  @doc """
  A panel as a page draws it, from one read of the files: `"panel"` (its id and
  name), `"widgets"` (its layout, hidden ones too), `"panels"` (`list/0`) and
  `"sizes"`. With no id, the first.
  """
  def board(id \\ nil) do
    widgets = Widgets.list()
    panels = all(widgets)

    with {:ok, panel} <- pick(panels, id) do
      {:ok,
       %{
         "panel" => Map.take(panel, ~w(id name)),
         "widgets" => laid(panel, widgets, true),
         "panels" => listed(panels),
         "sizes" => sizes()
       }}
    end
  end

  @doc """
  Every widget on every panel, panel by panel, in order, each as `layout/2`
  gives it with hidden ones, and with its `"panel"` and `"panel_name"`. With an
  id, only that panel's.
  """
  def placed(only \\ nil) do
    widgets = Widgets.list()

    for p <- all(widgets),
        only in [nil, p["id"]],
        w <- laid(p, widgets, true),
        do: Map.merge(w, %{"panel" => p["id"], "panel_name" => p["name"]})
  end

  @doc "How many columns and rows a widget has on its panel."
  def size_of(name) do
    size = Enum.find_value(all(), &(name in &1["widgets"] && &1["sizes"][name])) || "3x1"
    {c, r} = span(size)
    %{"columns" => c, "rows" => r}
  end

  defp laid(panel, widgets, hidden?) do
    by_name = Map.new(widgets, &{&1["name"], &1})
    on = Enum.flat_map(panel["widgets"], &List.wrap(by_name[&1]))
    {shown, hidden} = Enum.split_with(on, &(&1["name"] not in panel["hidden"]))

    sized = fn w, h ->
      size = panel["sizes"][w["name"]] || "3x1"
      {c, r} = span(size)
      Map.merge(w, %{"size" => size, "columns" => c, "rows" => r, "hidden" => h})
    end

    Enum.map(shown, &sized.(&1, false)) ++ if(hidden?, do: Enum.map(hidden, &sized.(&1, true)), else: [])
  end

  @doc "A new panel, last, named `name`. Its id comes from the name."
  def add(name) do
    with {:ok, name} <- named(name) do
      panels = all()
      ids = Enum.map(panels, & &1["id"])
      slug = slug(name)
      id = Enum.find([slug | for(n <- 2..99, do: "#{String.slice(slug, 0, 36)}-#{n}")], &(&1 not in ids))
      panel = Map.merge(@first, %{"id" => id, "name" => name})
      write!(panels ++ [panel])
      {:ok, panel}
    end
  end

  @doc """
  Changes a panel: any of `"name"`, `"order"` (its widgets' names), `"sizes"`
  (name to size), `"hidden"` (names) and `"project"` (an id, or nil for none). Its widgets that `order` leaves out keep
  their place after the rest. Every name must be a widget on it, and every size
  one `size/1` takes.
  """
  def put(id, %{} = change) do
    panels = all()

    with {:ok, panel} <- find(panels, id),
         on = MapSet.new(panel["widgets"]),
         {:ok, name} <- if(Map.has_key?(change, "name"), do: named(change["name"]), else: {:ok, panel["name"]}),
         {:ok, project} <- project(change, panel),
         {:ok, order} <- names(change, "order", panel["widgets"], on),
         {:ok, hidden} <- names(change, "hidden", panel["hidden"], on),
         {:ok, sizes} <- sizes(change["sizes"], panel["sizes"], on) do
      order = Enum.uniq(order)

      panel = %{
        panel
        | "name" => name,
          "widgets" => order ++ (panel["widgets"] -- order),
          "sizes" => sizes,
          "hidden" => Enum.uniq(hidden),
          "project" => project
      }

      write!(Enum.map(panels, &if(&1["id"] == panel["id"], do: panel, else: &1)))
      {:ok, panel}
    end
  end

  def put(_, _), do: {:error, "That isn't a change to a panel."}

  defp project(%{"project" => nil}, _), do: {:ok, nil}
  defp project(%{"project" => id}, _), do: if(Projects.get(id), do: {:ok, id}, else: {:error, "That project is gone."})
  defp project(_, panel), do: {:ok, panel["project"]}

  @doc "Takes every panel out of a project that's gone."
  def leave(project) do
    panels = stored()

    if Enum.any?(panels, &(&1["project"] == project)),
      do: write!(Enum.map(panels, &if(&1["project"] == project, do: %{&1 | "project" => nil}, else: &1)))

    :ok
  end

  @doc "Removes a panel. Its widgets aren't removed: they go to the first panel. The last panel stays."
  def remove(id) do
    panels = all()

    with {:ok, panel} <- find(panels, id) do
      case Enum.reject(panels, &(&1["id"] == panel["id"])) do
        [] ->
          {:error, "That's the only panel, so it stays. Rename it instead."}

        [first | rest] ->
          moved = Enum.reject(panel["widgets"], &(&1 in first["widgets"]))
          write!([%{first | "widgets" => first["widgets"] ++ moved} | rest])
          {:ok, panel}
      end
    end
  end

  @doc "Puts a widget on a panel, last. With `from`, it leaves that panel; otherwise it leaves every other one."
  def place(widget, id, from \\ :all) do
    panels = all()

    with {:ok, panel} <- find(panels, id),
         true <- Enum.any?(panels, &(widget in &1["widgets"])) || {:error, "There's no widget called #{inspect(widget)}."} do
      write!(
        Enum.map(panels, fn p ->
          cond do
            p["id"] == panel["id"] -> if(widget in p["widgets"], do: p, else: %{p | "widgets" => p["widgets"] ++ [widget]})
            from == :all or p["id"] == from -> drop(p, widget)
            true -> p
          end
        end)
      )

      {:ok, panel}
    end
  end

  @doc """
  Puts a widget at a place on its panel: `"first"`, `"last"`, or a number
  counted from 1. A number past the end is last.
  """
  def position(id, widget, at) do
    with {:ok, panel} <- get(id) do
      rest = List.delete(panel["widgets"], widget)

      index =
        case at do
          "first" -> 0
          "last" -> length(rest)
          n when is_integer(n) and n >= 1 -> min(n - 1, length(rest))
          _ -> nil
        end

      cond do
        widget not in panel["widgets"] -> {:error, "#{widget} isn't on #{panel["name"]}."}
        index == nil -> {:error, "A position is first, last, or a number from 1."}
        true -> put(panel["id"], %{"order" => List.insert_at(rest, index, widget)})
      end
    end
  end

  @doc "The id of the first panel a widget is on."
  def of(widget), do: Enum.find_value(all(), &(widget in &1["widgets"] && &1["id"]))

  @doc "Hides a widget on a panel, or shows it again."
  def hide(id, widget, hidden?) do
    with {:ok, panel} <- get(id) do
      put(panel["id"], %{"hidden" => if(hidden?, do: Enum.uniq([widget | panel["hidden"]]), else: List.delete(panel["hidden"], widget))})
    end
  end

  @doc "Forgets a widget that was removed, on every panel."
  def forget(name) do
    panels = stored()
    if Enum.any?(panels, &(name in &1["widgets"] or name in &1["hidden"])), do: write!(Enum.map(panels, &drop(&1, name)))
    :ok
  end

  defp drop(panel, name),
    do: %{
      panel
      | "widgets" => List.delete(panel["widgets"], name),
        "hidden" => List.delete(panel["hidden"], name),
        "sizes" => Map.delete(panel["sizes"], name)
    }

  defp find(panels, nil), do: {:ok, hd(panels)}

  defp find(panels, id) do
    case Enum.find(panels, &(&1["id"] == id)) do
      nil -> {:error, "There's no panel called #{inspect(id)}."}
      panel -> {:ok, panel}
    end
  end

  # What's in the file, made whole: always one panel at least.
  defp stored do
    panels =
      with {:ok, body} <- File.read(path()), {:ok, %{} = file} <- JSON.decode(body) do
        case file do
          %{"panels" => list} when is_list(list) -> list |> Enum.filter(&is_map/1) |> Enum.map(&clean/1) |> Enum.uniq_by(& &1["id"])
          # Before panels had names: one panel, its order the widgets'.
          %{} -> [clean(Map.merge(@first, %{"widgets" => file["order"], "sizes" => file["sizes"], "hidden" => file["hidden"]}))]
        end
      else
        _ -> []
      end

    panels = Enum.reject(panels, &(&1["id"] == ""))
    if panels == [], do: [@first], else: panels
  end

  defp clean(p) do
    %{
      "id" => if(is_binary(p["id"]), do: slug(p["id"]), else: ""),
      "name" => if(is_binary(p["name"]) and String.trim(p["name"]) != "", do: String.trim(p["name"]), else: "Panel"),
      "widgets" => p["widgets"] |> strings() |> Enum.uniq(),
      "sizes" =>
        for({name, size} <- if(is_map(p["sizes"]), do: p["sizes"], else: %{}), {:ok, size} <- [size(size)], into: %{}, do: {name, size}),
      "hidden" => strings(p["hidden"]),
      "project" => if(is_binary(p["project"]), do: p["project"])
    }
  end

  defp named(name) when is_binary(name) do
    name = name |> String.trim() |> String.replace(~r/\s+/, " ")

    cond do
      name == "" -> {:error, "A panel needs a name."}
      String.length(name) > 40 -> {:error, "Keep a panel's name under 40 characters."}
      true -> {:ok, name}
    end
  end

  defp named(_), do: {:error, "A panel needs a name."}

  defp slug(text) do
    slug = text |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-") |> String.trim("-") |> String.slice(0, 40) |> String.trim("-")
    if slug == "", do: "panel", else: slug
  end

  defp names(change, key, now, on) do
    case Map.fetch(change, key) do
      :error ->
        {:ok, now}

      {:ok, list} when is_list(list) ->
        case Enum.find(list, &(not is_binary(&1) or not MapSet.member?(on, &1))) do
          nil -> {:ok, list}
          bad -> {:error, "There's no widget called #{inspect(bad)} on this panel."}
        end

      _ ->
        {:error, "#{key} should be a list of widget names."}
    end
  end

  defp sizes(nil, now, _), do: {:ok, now}

  defp sizes(%{} = given, now, on) do
    Enum.reduce_while(given, {:ok, now}, fn {name, size}, {:ok, acc} ->
      case {MapSet.member?(on, name), size(size)} do
        {false, _} ->
          {:halt, {:error, "There's no widget called #{inspect(name)} on this panel."}}

        {true, {:ok, size}} ->
          {:cont, {:ok, Map.put(acc, name, size)}}

        {true, :error} ->
          {:halt,
           {:error,
            "A size is columns x rows, such as 3x2 (1 to #{@columns} columns, 1 to #{@rows} rows), or one of: #{Enum.map_join(@named, ", ", &elem(&1, 0))}."}}
      end
    end)
  end

  defp sizes(_, _, _), do: {:error, "sizes should map widget names to sizes."}

  defp strings(list) when is_list(list), do: Enum.filter(list, &is_binary/1)
  defp strings(_), do: []

  defp write!(panels), do: WhittleAssistant.write!(path(), JSON.encode!(%{"panels" => panels}))
end
