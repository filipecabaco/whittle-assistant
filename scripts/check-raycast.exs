#!/usr/bin/env elixir
# Checks the Raycast extension without installing anything:
# every command in package.json has its file, the icon is there, every component
# an answer can hold is drawn in widget.js,
# each file parses (with node, if it's installed), and nothing reaches past
# Whittle Assistant and the `whittle` command.
#
#   elixir scripts/check-raycast.exs

defmodule CheckRaycast do
  @dir Path.expand("../raycast", __DIR__)

  def run do
    manifest = @dir |> Path.join("package.json") |> File.read!() |> JSON.decode!()
    files = Path.wildcard(Path.join(@dir, "**/*.js"))

    problems =
      Enum.flat_map(manifest["commands"], &missing("#{&1["name"]}.js")) ++
        missing("assets/#{manifest["icon"]}") ++
        undrawn() ++
        Enum.flat_map(files, &parses/1) ++
        Enum.flat_map(files, &no_way_out/1)

    case problems do
      [] ->
        IO.puts("ok: #{length(manifest["commands"])} commands, #{length(files)} files")

      _ ->
        Enum.each(problems, &IO.puts(:stderr, &1))
        System.halt(1)
    end
  end

  defp missing(file), do: if(File.exists?(Path.join(@dir, file)), do: [], else: ["missing: raycast/#{file}"])

  # The kit's components, from its catalogue, less those with something to press or type in,
  # which a picture leaves out (WhittleAssistant.Kit's @interactive; it draws `result`).
  defp undrawn do
    kit = File.read!(Path.expand("../cli/lib/whittle_assistant/kit.ex", __DIR__))
    drawn = File.read!(Path.join(@dir, "widget.js"))
    [_, interactive] = Regex.run(~r/@interactive ~w\(([^)]*)\)/, kit)
    names = for [_, name] <- Regex.scan(~r/^    "([a-z]+)" => %\{/m, kit), do: name

    for name <- names -- (String.split(interactive) -- ["result"]), not (drawn =~ ~r/^  #{name}(\(|:)/m), do: "raycast/widget.js doesn't draw #{name}"
  end

  defp parses(file) do
    case System.find_executable("node") do
      nil ->
        []

      node ->
        case System.cmd(node, ["--check", file], stderr_to_stdout: true) do
          {_, 0} -> []
          {out, _} -> ["doesn't parse: #{file}\n#{out}"]
        end
    end
  end

  # What the extension may reach: Whittle Assistant, on this Mac.
  @local ["127.0.0.1:4749"]
  @assistant ~s(const ASSISTANT = "http://127.0.0.1:4749";)
  # The programs it may start.
  @programs [~s("whittle"), ~s("whittle-assistant")]

  # The extension runs outside Whittle's sandbox, so it may only talk to Whittle and Whittle Assistant.
  defp no_way_out(file) do
    code = File.read!(file)

    # The one way out: opening a page on GitHub or Linear that someone chose, in their browser.
    code =
      if Path.basename(file) == "result.js",
        do: String.replace(code, "/^https:\\/\\/(github\\.com|linear\\.app)\\//.test(row.url) ? h(Action.OpenInBrowser", ""),
        else: code

    # The name every SVG carries. It says what the markup is; nothing goes there.
    code = String.replace(code, ~s(<svg xmlns="http://www.w3.org/2000/svg" ), "<svg ")

    hosts = for [_, host] <- Regex.scan(~r{https?://([^/"'`]+)}, code), host not in @local, do: "#{file} names #{host}"

    # Every fetch goes to one of those, written out, or to ASSISTANT where it's defined as the assistant.
    fetches =
      for [_, to] <- Regex.scan(~r/\bfetch\(\s*([^,)]*)/, code),
          not (to =~ ~r{^["`]http://127\.0\.0\.1:4749/} or (String.starts_with?(to, "`${ASSISTANT}") and code =~ @assistant)),
          do: "#{file} fetches #{to}"

    # Called as the extension calls them, after taking them from child_process; a regex's .exec isn't one.
    programs =
      for [_, program] <- Regex.scan(~r/(?<![\w.])(?:execFile|spawn|exec|execSync|execFileSync|spawnSync|fork)\(\s*([^,)]*)/, code),
          program not in @programs,
          do: "#{file} runs #{program}"

    banned =
      if code =~ ~r/require\("(node:)?(https?|http2|net|dns|tls|dgram)"\)|WebSocket|XMLHttpRequest|EventSource|OpenInBrowser|\bAI\.ask/,
        do: ["#{file} reaches past Whittle"],
        else: []

    hosts ++ fetches ++ programs ++ banned
  end
end

CheckRaycast.run()
