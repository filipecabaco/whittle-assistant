defmodule WhittleAssistant.Files do
  @moduledoc """
  What's attached to a chat message: pictures, PDFs and text files, kept in
  `files/` in the assistant's folder, readable only by this user, until the
  chat they're in is deleted.

  What a file is goes by its first bytes, not its name. A picture or a PDF has
  a small preview, which macOS makes (`qlmanage`), and a picture too big for a
  model is made smaller (`sips`). Where those aren't there, such as an iPhone,
  a PNG or JPEG is shown and sent as it is.

  Whittle reads the words in a PDF, and shows a picture to a large model that
  sees, or else gives it the words in it. Sound and video can't be read by any
  model here, so they're turned away with that said.
  """

  @most 25_000_000
  @text 100_000
  @wide 2400
  @unsent 86_400
  @types %{
    "png" => {"image", "image/png"},
    "jpg" => {"image", "image/jpeg"},
    "gif" => {"image", "image/gif"},
    "webp" => {"image", "image/webp"},
    "heic" => {"image", "image/heic"},
    "tiff" => {"image", "image/tiff"},
    "pdf" => {"pdf", "application/pdf"},
    "txt" => {"text", "text/plain"}
  }

  def most, do: @most

  defp folder, do: Path.join(WhittleAssistant.home(), "files")

  @doc "Keeps a file: `{:ok, %{\"id\", \"name\", \"kind\", \"size\"}}`, or why it can't be attached."
  def add(name, bytes) do
    name = named(name)

    with :ok <- if(byte_size(bytes) > @most, do: {:error, "#{name} is over #{div(@most, 1_000_000)} MB."}, else: :ok),
         ext when is_binary(ext) <- type(bytes) || {:error, turned_away(name, bytes)} do
      sweep()
      id = Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)
      {kind, _} = @types[ext]
      file = %{"id" => id, "name" => name, "kind" => kind, "size" => byte_size(bytes)}
      WhittleAssistant.write!(Path.join(folder(), "#{id}.#{ext}"), bytes)
      WhittleAssistant.write!(Path.join(folder(), "#{id}.json"), JSON.encode!(Map.merge(file, %{"ext" => ext, "sent" => false})))
      {:ok, file}
    end
  end

  # Only for showing: a last part of a path, on one line.
  defp named(name) do
    name = name |> to_string() |> String.replace_invalid() |> Path.basename() |> String.replace(~r/[\p{Cc}\p{Cf}]+/u, " ")
    if String.trim(name) == "", do: "Pasted picture", else: name |> String.trim() |> String.slice(0, 120)
  end

  @doc false
  # What it is, by its first bytes.
  def type(<<0x89, "PNG\r\n", 0x1A, "\n", _::binary>>), do: "png"
  def type(<<0xFF, 0xD8, 0xFF, _::binary>>), do: "jpg"
  def type(<<"GIF8", _::binary>>), do: "gif"
  def type(<<"RIFF", _::32, "WEBP", _::binary>>), do: "webp"
  def type(<<_::32, "ftyp", brand::binary-size(4), _::binary>>) when brand in ~w(heic heix mif1 msf1 heim heis), do: "heic"
  def type(<<_::32, "ftyp", _::binary>>), do: nil
  def type(<<"II*", 0, _::binary>>), do: "tiff"
  def type(<<"MM", 0, "*", _::binary>>), do: "tiff"
  def type(<<"%PDF-", _::binary>>), do: "pdf"
  def type(bytes) when bytes != "", do: if(String.valid?(bytes) and not String.contains?(bytes, <<0>>), do: "txt")
  def type(_), do: nil

  defp turned_away(name, ""), do: "#{name} is empty."

  defp turned_away(name, _) do
    if String.downcase(Path.extname(name)) in ~w(.mp3 .m4a .wav .aac .flac .mp4 .mov .m4v .webm .mkv .avi),
      do: "#{name} is sound or video, which no model here can take yet.",
      else: "#{name} isn't a picture, a PDF or text."
  end

  @doc "The files called `ids`, in that order; one that's gone is left out."
  def get(ids), do: for(id <- List.wrap(ids), {:ok, f} <- [meta(id)], do: Map.take(f, ~w(id name kind size)))

  defp meta(id) do
    with true <- is_binary(id) and id =~ ~r/\A[A-Za-z0-9_-]{16}\z/,
         {:ok, json} <- File.read(Path.join(folder(), "#{id}.json")),
         {:ok, %{"ext" => ext} = f} when is_map_key(@types, ext) <- JSON.decode(json) do
      {:ok, f}
    else
      _ -> {:error, "That file is no longer kept."}
    end
  end

  defp path(%{"id" => id, "ext" => ext}), do: Path.join(folder(), "#{id}.#{ext}")

  @doc "Marks them as in a chat, so they're kept until it's deleted."
  def sent(files) do
    for %{"id" => id} <- files, {:ok, f} <- [meta(id)] do
      WhittleAssistant.write!(Path.join(folder(), "#{id}.json"), JSON.encode!(Map.put(f, "sent", true)))
    end

    :ok
  end

  @doc "Deletes them, with their previews."
  def remove(files) do
    for f <- files, id = if(is_map(f), do: f["id"], else: f), {:ok, _} <- [meta(id)] do
      folder() |> File.ls!() |> Enum.filter(&String.starts_with?(&1, id <> ".")) |> Enum.each(&File.rm(Path.join(folder(), &1)))
    end

    {:ok, %{}}
  end

  # What was attached and never sent goes after a day.
  defp sweep do
    old = System.os_time(:second) - @unsent

    for file <- Path.wildcard(Path.join(folder(), "*.json")),
        {:ok, %{mtime: at}} when at < old <- [File.stat(file, time: :posix)],
        {:ok, %{"sent" => false} = f} <- [meta(Path.basename(file, ".json"))],
        do: remove([f])
  end

  @doc "What the page shows of one: `{:ok, type, bytes}`. `:small` is a preview, and `:whole` the picture."
  def show(id, size) do
    with {:ok, f} <- meta(id), {:ok, type, path} <- shown(f, size), {:ok, bytes} <- File.read(path) do
      {:ok, type, bytes}
    else
      _ -> {:error, "There's no preview of that."}
    end
  end

  defp shown(f, :small) do
    small = Path.join(folder(), f["id"] <> ".small.png")

    cond do
      f["kind"] == "text" -> :none
      File.exists?(small) or preview(f, small) -> {:ok, "image/png", small}
      true -> shown(f, :whole)
    end
  end

  defp shown(%{"kind" => "image"} = f, :whole), do: usable(f)
  defp shown(_, _), do: :none

  # Quick Look names what it makes after the file, so it works in a folder of its own. env starts it, as
  # qlmanage is a link, and packed, the assistant can't start a link itself.
  defp preview(f, small) do
    dir = small <> ".dir"
    File.mkdir_p!(dir)

    try do
      tool("/usr/bin/env", ["/usr/bin/qlmanage", "-t", "-s", "320", "-o", dir, path(f)]) &&
        case Path.wildcard(Path.join(dir, "*.png")) do
          [made | _] -> File.chmod(made, 0o600) == :ok and File.rename(made, small) == :ok
          _ -> false
        end
    after
      File.rm_rf(dir)
    end
  end

  # A picture as PNG or JPEG, no wider or taller than a model can use.
  defp usable(%{"ext" => ext} = f) do
    to = if ext in ~w(png gif), do: "png", else: "jpg"
    made = Path.join(folder(), "#{f["id"]}.use.#{to}")
    {_, type} = @types[to]

    cond do
      File.exists?(made) -> {:ok, type, made}
      ext == to and not big?(path(f)) -> {:ok, type, path(f)}
      smaller(path(f), made, to) -> {:ok, type, made}
      ext == to -> {:ok, type, path(f)}
      true -> :none
    end
  end

  defp big?(path) do
    case tool("/usr/bin/sips", ["-g", "pixelWidth", "-g", "pixelHeight", path]) do
      out when is_binary(out) -> ~r/pixel\w+: (\d+)/ |> Regex.scan(out) |> Enum.any?(fn [_, n] -> String.to_integer(n) > @wide end)
      _ -> false
    end
  end

  defp smaller(from, made, to) do
    size = if big?(from), do: ["-Z", "#{@wide}"], else: []
    format = if to == "jpg", do: "jpeg", else: "png"
    tool("/usr/bin/sips", ["-s", "format", format] ++ size ++ [from, "--out", made])
    File.exists?(made) and File.chmod(made, 0o600) == :ok
  end

  # What it printed, or nil if it isn't here, failed or took over 20 seconds.
  # It's tried rather than looked for: packed, the assistant can run these but doesn't see them in /usr/bin.
  defp tool(program, args) do
    run = fn ->
      try do
        System.cmd(program, args, stderr_to_stdout: true)
      rescue
        ErlangError -> nil
      end
    end

    task = Task.async(run)

    case Task.yield(task, 20_000) || Task.shutdown(task, :brutal_kill) do
      {:ok, {out, 0}} -> out
      _ -> nil
    end
  end

  @doc "They as ACP's content blocks, for `WhittleAssistant.Large.ask/2`'s `files:`."
  def blocks(files) do
    for %{"id" => id} <- files, {:ok, f} <- [meta(id)], block = block(f), do: block
  end

  defp block(%{"kind" => "image"} = f) do
    with {:ok, type, path} <- usable(f),
         {:ok, bytes} <- File.read(path),
         do: %{"type" => "image", "mimeType" => type, "data" => Base.encode64(bytes)},
         else: (_ -> nil)
  end

  defp block(%{"kind" => "pdf"} = f) do
    with {:ok, bytes} <- File.read(path(f)),
         do: resource(f, %{"mimeType" => "application/pdf", "blob" => Base.encode64(bytes)}),
         else: (_ -> nil)
  end

  defp block(f) do
    with {:ok, text} <- File.read(path(f)) do
      cut = if String.length(text) > @text, do: String.slice(text, 0, @text) <> "\n[Cut here, at #{@text} characters.]", else: text
      resource(f, %{"mimeType" => "text/plain", "text" => cut})
    else
      _ -> nil
    end
  end

  defp resource(f, what), do: %{"type" => "resource", "resource" => Map.put(what, "uri", f["name"])}
end
