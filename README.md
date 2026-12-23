<p align="center"><img src="Sources/MuroApp/AppIcon.svg" width="96" alt=""></p>
<h1 align="center">Muro</h1>
<p align="center">A dashboard for the small screen next to your Mac.<br>Your music and its lyrics, the weather, your next events.</p>
<p align="center"><a href="https://github.com/atelier-sam/muro/releases/latest"><b>Download for Mac</b></a> &nbsp;·&nbsp; <a href="https://muro.atelier-sam.fr">Website</a> &nbsp;·&nbsp; <a href="docs/plugins.en.md">Write a plugin</a> &nbsp;·&nbsp; <a href="README.fr.md">Français</a></p>

<a href="https://muro.atelier-sam.fr"><img src="docs/images/muro-en.webp" width="100%" alt="Muro on a small desktop screen: music with lyrics, then the day's weather and events, the home at night, and a service that stops answering."></a>

Muro is built with SwiftUI and laid out for a 5-inch, 1280 × 720 display viewed up close. It runs entirely on your Mac: no account, no server, no analytics.

## What it shows

- **Music**: whatever is playing on this Mac, with artwork, controls, and synced lyrics when they exist. It goes full screen when nothing else needs you. Connect Spotify to add volume, playlist and queue.
- **Events**: from the Calendar app, or from a private iCal address. Read only.
- **Weather**: from [Open-Meteo](https://open-meteo.com), no account needed.
- **Services**: HTTP and TCP checks from your Mac, with notifications on the Mac or through Telegram.
- **Home**: devices exposed by a plugin, such as Home Assistant.
- **Your own plugins**: a script, a file, a web address, or a sandboxed WebAssembly module.

| Music, full screen | Your day |
|---|---|
| ![Artwork, controls and synced lyrics](docs/images/music-en.webp) | ![Music, weather for the next hours and next events](docs/images/day-en.webp) |

You arrange the cards directly on the wall. When something breaks, its card takes the large slot until it's fixed.

The app follows your Mac's language: French if that's your first language, English otherwise. Some technical messages for plugin authors are still in French.

## Install

You need a Mac with Apple silicon and macOS 14 or later.

1. Download `Muro-x.y.z.zip` from the [latest release](../../releases/latest) and unzip it.
2. Drag Muro to Applications and open it.
3. Move its window to your small screen and make it full screen.

The app is signed and notarized by Apple. It offers to check for updates once a day; you can change this in **Settings › Advanced**.

## Build

You need Swift 6.3, Rust and CMake.

```sh
swift build -c release --product Muro
Scripts/dev-build.sh   # makes build/Muro.app
```

The app built this way has an ad hoc signature: macOS may ask for permissions again after each build.

## Watch your services

Create `services.yaml` in `~/Library/Application Support/Muro/`:

```yaml
poll_interval_seconds: 30
services:
  - id: blog
    name: Blog
    type: http
    url: https://example.com/
    ok_codes: [200, 301]
    timeout_seconds: 10
    monitored_by: [mac]
  - id: nas
    name: NAS
    type: tcp
    host: 192.0.2.10
    port: 445
    monitored_by: [mac]
```

A service without `monitored_by: [mac]` is ignored.

## Write a plugin

A plugin is a folder with a `plugin.json` file. It provides data; Muro draws it. A plugin can't choose its place on the wall, and nothing runs until you've read what it will do and approved it. If its files change, it's suspended until you approve it again.

`exec` plugins run with your own permissions, without a sandbox. `wasm` plugins run in one, and can only read the sites they declare. Prefer `wasm` when you share a plugin.

```sh
cd plugin-sdk
cargo build --release -p dashboard-plugin-cli
target/release/dashboard-plugin init ~/my-plugins/clock --composant stat --formes small,medium
target/release/dashboard-plugin validate ~/my-plugins/clock
```

Start with [Write a plugin](docs/plugins.en.md). The full contract is in [docs/plugins.md](docs/plugins.md), in French for now. Examples are in [plugin-sdk/exemples](plugin-sdk/exemples).

## Privacy

Tokens are stored in the macOS keychain. There is no tracking and no Muro server. Here is what the app contacts:

- **Lyrics, for each new track:** the title and artist go to [LRCLIB](https://lrclib.net). For a Spotify track, its ID is also used to look for lyrics in the [AMLL database](https://github.com/amll-dev/amll-ttml-db) on GitHub. You can turn this off in Settings › Plugins › Music.
- **Services:** the ones you list. To tell a service outage from a network outage, the app also checks that `1.1.1.1` can be reached; you can change this address in `services.yaml`.
- **What you set up:** Open-Meteo for weather, Spotify, your iCal address, Telegram, and the sites your plugins declare.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). To report a vulnerability, see [SECURITY.md](SECURITY.md).

## License

Apache License 2.0. See [LICENSE](LICENSE), and [NOTICE](NOTICE) for the fonts and components by other authors.
