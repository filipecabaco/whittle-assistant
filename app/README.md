# Whittle Assistant for Mac

The assistant from `cli/` in a window of its own. The window is a [Tauri](https://tauri.app) app, made with [ex_tauri](https://github.com/filipecabaco/ex_tauri). Its backend is this Mix project, which serves `WhittleAssistant.Server` from `../cli`, packed into one file by [Ampoule](https://github.com/filipecabaco/ampoule) and carried inside the app.

When the window opens, it starts the backend on a free port and shows it. The backend also serves on 4749, where Raycast and `whittle-assistant` look, unless `whittle-assistant serve` already has that port. Closing the window stops the backend, then runs `whittle stop`, which unloads every model, whatever else was using them.

The app runs `whittle` from your PATH or `~/.local/bin/whittle`, and keeps its data where the CLI does: `~/.local/share/whittle-assistant` and `~/.whittle`.

## What you need

[mise](https://mise.jdx.dev) installs the rest from `mise.toml`: Erlang, Elixir, Rust and Ampoule. Building the window also needs Xcode's command line tools (`xcode-select --install`).

```sh
cd app
mise install
mise run setup
```

`setup` gets the Mix dependencies and installs the Tauri CLI into `_build/_tauri`. The first time takes a few minutes, since cargo builds it.

## Run it while you work on it

```sh
mise run dev
```

This builds the window (the first Rust build takes a few minutes; later ones take seconds) and runs the backend with `mix run --no-halt` from this folder. The window serves on 4750, and on 4749 when that's free.

## Build the app

```sh
mise run package
```

That packs the backend with Ampoule into `burrito_out/whittle_assistant_app-aarch64-apple-darwin`, then builds the window around it. You get:

- `src-tauri/target/release/bundle/macos/Whittle Assistant.app`
- `src-tauri/target/release/bundle/dmg/Whittle Assistant_0.1.0_aarch64.dmg`

The app is signed ad hoc, not with a Developer ID, so a copy downloaded from the internet is stopped by Gatekeeper. One you built yourself opens.

## A new window

Releases are packed on Linux, which can't build the window, so `scripts/pack-app.exs` takes it from an earlier release and puts the new server in it. After a change in `src-tauri/`, its `--check` fails in CI until there's a new one:

1. Commit and push the change, then build the window: `mise run window`. It makes `_build/window.zip`, with an empty file where the server goes and none of this Mac's folders in it, and prints its SHA-256 and what it was built from.
2. Try the app it built, in `src-tauri/target/release/bundle/macos`.
3. Put the zip in a release of its own that isn't the latest: `gh release create window-N _build/window.zip --prerelease --latest=false --target "$(git rev-parse HEAD)"`
4. In `scripts/pack-app.exs`, set `@window` to its address, and `@sha256` and `@source` to what step 1 printed.

## Files

- `lib/whittle_assistant_app.ex`: starts the server on the window's port and 4749, and the part of ex_tauri that stops it when the window goes. If `whittle-assistant serve` has 4749, it puts that server's key back in the key file, so Raycast keeps working. It also gives the backend a PWD when the Finder gave it none, since whittle needs one.
- `config/config.exs`: the app's name, the dev port and the window's size.
- `ampoule.toml`: what the packed backend may do: use your home, run `whittle` and `/usr/bin/open`.
- `src-tauri/`: the window. `src/main.rs` came from ex_tauri's template, trimmed to what this app uses: no Windows, Burrito, tray or launch token, and none of its notifications. It adds `~/.local/bin`, `/opt/homebrew/bin` and `/usr/local/bin` to the backend's PATH, since an app opened from the Finder gets only the system's.

- `src-tauri/src/mac.rs`: what makes it a Mac window: the menu bar, the Settings window, the glass behind the sidebar, the accent colour, and remembering where the window was. The glass is AppKit's `NSGlassEffectView`, since Tauri has only the older materials; before macOS 26 the window uses the sidebar material from `tauri.conf.json`. The web view is see-through so that shows, which needs `macOSPrivateApi`, so this app couldn't go in the App Store.
- `src-tauri/src/jobs.rs`: notifications for Whittle's scheduled jobs. It runs `whittle jobs watch` once there's a job and the person has allowed notifications, and a click opens `/scheduled/RUN`. It uses macOS's own `UNUserNotificationCenter`, since the ones Tauri sends can't be clicked on a Mac. That needs the app to be signed whole. `site/install.sh` does it on the Mac it installs on, as the server is swapped in after the window is built.
- `src-tauri/capabilities/theme.json`: the one thing the pages may ask of the window, to be light or dark.

While the backend starts, the window shows Whittle's mark, pulsing. That page is the `data:` address in `tauri.conf.json`, as base64. Tauri doesn't escape it, so it can't have a `#`, `%` or `?` in it: colours are `rgb()` and heights `vh`. The window stays hidden until that page is drawn, and the glass until the sidebar comes.

A menu item calls `WhittleMenu(name)` in the page, and `cli/priv/kit/kit.js` runs the command registered under that name. The look is in `cli/priv/kit/mac.css`.

The icons in `src-tauri/icons` come from Whittle's `site/assets/brand/app-icon.svg`, drawn at 824 pixels with rounded corners on a 1024 pixel canvas, as macOS icons are:

```sh
rsvg-convert -w 824 -h 824 app-icon.svg -o square.png
magick square.png -alpha set \( -size 824x824 xc:black -fill white -draw "roundrectangle 0,0 823,823 185,185" \) \
  -alpha off -compose CopyOpacity -composite rounded.png
magick -size 1024x1024 xc:none rounded.png -gravity center -compose over -composite app-icon.png
mix ex_tauri.icon app-icon.png
```

The same steps on `app-icon-dark.svg` give `icon-dark.png`. Tauri has no dark app icon, so it is kept beside the others for when macOS can use it. Raycast picks `raycast/assets/whittle@dark.png` in its dark theme.
