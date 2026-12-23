# Puts together Whittle Assistant.app for a release, on Linux or a Mac:
#
#   elixir scripts/pack-app.exs --check
#   elixir scripts/pack-app.exs SERVER VERSION OUT.zip
#
# The app is a window (Tauri, app/src-tauri), which only a Mac can build, and the
# server it starts, which Ampoule packs for the Mac from anywhere. The window
# rarely changes, so it's taken from a release that has it, checked against the
# SHA-256 below, and given the new server and version.
#
# When app/src-tauri changes, --check fails until there's a new window: app/README.md.

defmodule PackApp do
  @window "https://github.com/filipecabaco/whittle-assistant/releases/download/v0.1.31/whittle-assistant-app-aarch64-darwin.zip"
  @sha256 "06096c9ce6832b8188fa4e19cca03790295ae6247130a40c7d59431a3e6a2779"
  # git rev-parse HEAD:app/src-tauri, for the source that window was built from.
  @source "8f44596e6c9b0821d173935e855033a2bb6f4140"

  @app "Whittle Assistant.app"
  @root Path.dirname(__DIR__)

  def run(["--check"]) do
    check!()
    IO.puts("ok: the released window is what app/src-tauri builds")
  end

  def run([server, version, out]) do
    check!()
    [server, out] = Enum.map([server, out], &Path.expand/1)
    version =~ ~r/^\d+\.\d+\.\d+$/ || fail("#{version} isn't a version, such as 0.1.40.")

    dir = Path.join(System.tmp_dir!(), "pack-app-#{System.unique_integer([:positive])}-#{System.pid()}")
    File.mkdir_p!(dir)

    try do
      zip = Path.join(dir, "window.zip")
      sh!("curl", ["-fsSL", "--retry", "3", "-o", zip, @window])
      got = :crypto.hash(:sha256, File.read!(zip)) |> Base.encode16(case: :lower)
      got == @sha256 || fail("The window's SHA-256 is #{got}, not #{@sha256}.")
      sh!("unzip", ["-q", zip, "-d", dir])

      contents = Path.join([dir, @app, "Contents"])
      sidecar = Path.join(contents, "MacOS/whittle_assistant_app")
      File.exists?(sidecar) || fail("The window has no server to replace, at #{sidecar}.")
      File.cp!(server, sidecar)
      File.chmod!(sidecar, 0o755)

      plist = Path.join(contents, "Info.plist")
      File.write!(plist, Enum.reduce(~w(CFBundleShortVersionString CFBundleVersion), File.read!(plist), &version(&2, &1, version)))

      File.rm(out)
      sh!("zip", ["-q", "-r", "-X", out, @app], cd: dir)
      IO.puts("Packed #{out}: #{@app} #{version}")
    after
      File.rm_rf!(dir)
    end
  end

  def run(_), do: fail("elixir scripts/pack-app.exs --check, or SERVER VERSION OUT.zip")

  defp check! do
    source = String.trim(sh!("git", ["rev-parse", "HEAD:app/src-tauri"], cd: @root))

    source == @source ||
      fail("app/src-tauri has changed since the window releases use was built. Build a new one on a Mac: app/README.md, A new window.")
  end

  defp version(plist, key, version) do
    pattern = ~r{(<key>#{key}</key>\s*<string>)[^<]*(</string>)}
    plist =~ pattern || fail("Info.plist has no #{key}.")
    Regex.replace(pattern, plist, "\\g{1}#{version}\\g{2}")
  end

  defp sh!(program, args, opts \\ []) do
    case System.cmd(program, args, [stderr_to_stdout: true] ++ opts) do
      {out, 0} -> out
      {out, code} -> fail("#{program} stopped with #{code}:\n#{out}")
    end
  end

  defp fail(why) do
    IO.puts(:stderr, why)
    exit({:shutdown, 1})
  end
end

PackApp.run(System.argv())
