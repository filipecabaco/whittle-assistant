# Builds the website into docs/. Run from the repository: elixir site/build.exs
#
# What the Raycast extension has is read from raycast/package.json at build
# time, so the page lists what's there, whatever the commands are called.

defmodule Site do
  def h(nil), do: ""

  def h(text) do
    text
    |> to_string()
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&#39;")
  end

  def build do
    manifest = "raycast/package.json" |> File.read!() |> JSON.decode!()
    commands = List.wrap(manifest["commands"])

    # Changes when the CSS or script does, so a browser doesn't keep an old copy.
    v = :crypto.hash(:sha256, File.read!("site/style.css") <> File.read!("site/app.js")) |> Base.encode16(case: :lower) |> binary_part(0, 8)

    html =
      EEx.eval_file("site/index.html.eex",
        assigns: [commands: commands, v: v],
        engine: EEx.SmartEngine
      )

    File.rm_rf!("docs")
    File.mkdir_p!("docs")
    File.write!("docs/index.html", html)
    File.cp!("site/style.css", "docs/style.css")
    File.cp!("site/app.js", "docs/app.js")
    # Fonts and icons. Nothing on the page comes from anywhere else.
    File.cp_r!("site/assets", "docs/assets")
    File.cp!("site/assets/brand/favicon.ico", "docs/favicon.ico")
    # curl -fsSL https://filipecabaco.github.io/whittle-assistant/install.sh | sh
    File.cp!("site/install.sh", "docs/install.sh")
    # GitHub Pages shouldn't run it through Jekyll.
    File.write!("docs/.nojekyll", "")
    IO.puts("Built docs/index.html: #{length(commands)} commands.")
  end
end

Site.build()
