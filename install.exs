#!/usr/bin/env elixir
# Installs Whittle Assistant's Raycast extension from this clone, for working on
# it. Everyone else uses the installer:
#
#   curl -fsSL https://filipecabaco.github.io/whittle-assistant/install.sh | sh
#
# From a clone:
#
#   elixir install.exs            check it, check Whittle, then have Raycast import it
#   elixir install.exs --dry-run  do the checks and print the import link, without opening Raycast
#
# Raycast imports a folder through its
# import-extension link, and keeps its own copy. The extension is plain JavaScript,
# so there's nothing to compile; the build is checking it, then handing Raycast
# raycast/ as it is. Run it again after pulling changes.

defmodule Install do
  @root __DIR__
  @dir Path.join(@root, "raycast")

  def run(argv) do
    {opts, _} = OptionParser.parse!(argv, strict: [dry_run: :boolean])

    check!()
    whittle!()

    if opts[:dry_run] do
      IO.puts("Ready. Raycast would be opened at:\n#{link()}")
    else
      System.cmd("open", [link()], stderr_to_stdout: true)

      IO.puts("""
      Raycast will ask to import #{title()}.
      If nothing opens, run Import Extension in Raycast and choose:
      #{@dir}\
      """)
    end
  end

  defp check! do
    case System.cmd("elixir", [Path.join(@root, "scripts/check-raycast.exs")], stderr_to_stdout: true) do
      {out, 0} -> IO.write(out)
      {out, _} -> fail("The extension didn't pass its checks:\n#{out}")
    end
  end

  # The extension runs `whittle` from ~/.local/bin, so check that one answers in JSON.
  defp whittle! do
    bin = Path.expand("~/.local/bin/whittle")
    bin = if File.exists?(bin), do: bin, else: System.find_executable("whittle")

    unless bin, do: fail("Whittle isn't installed. Install it first: https://filipecabaco.github.io/whittle/#install")

    case System.cmd(bin, ["list", "--json"], stderr_to_stdout: true) do
      {out, 0} ->
        case JSON.decode(out) do
          {:ok, models} when is_list(models) -> IO.puts("ok: Whittle answers (#{length(models)} models)")
          _ -> fail("This version of Whittle is too old for the extension. Update Whittle first.")
        end

      {out, _} ->
        fail("Whittle didn't answer: #{String.trim(out)}")
    end
  end

  # What Raycast calls the extension, from its package.json.
  defp title do
    with {:ok, body} <- File.read(Path.join(@dir, "package.json")),
         {:ok, %{"title" => title}} when is_binary(title) <- JSON.decode(body) do
      title
    else
      _ -> "the extension"
    end
  end

  # As Whittle's was. The folder part of this link isn't documented, so it may stop working.
  defp link do
    context = JSON.encode!(%{path: @dir, showOnboarding: false})
    "raycast://extensions/raycast/developer/import-extension?" <> URI.encode_query(%{launchContext: context}, :rfc3986)
  end

  defp fail(why) do
    IO.puts(:stderr, why)
    System.halt(1)
  end
end

Install.run(System.argv())
