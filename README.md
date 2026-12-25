<p align="center"><img src="Sources/MuroApp/AppIcon.svg" width="96" alt=""></p>
<h1 align="center">Muro</h1>
<p align="center">A dashboard for the small screen next to your Mac.<br>Your music and its lyrics, the weather, your next events.</p>
<p align="center"><a href="https://github.com/atelier-sam/muro/releases/latest"><b>Download for Mac</b></a> &nbsp;·&nbsp; <a href="https://muro.atelier-sam.fr">Website</a> &nbsp;·&nbsp; <a href="docs/plugins.en.md">Write a plugin</a> &nbsp;·&nbsp; <a href="README.fr.md">Français</a></p>

<a href="https://muro.atelier-sam.fr"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/banner-night-en.webp"><img src="docs/images/banner-day-en.webp" width="100%" alt="A dashboard for the small screen next to your Mac. A small beige computer on a desk, its screen showing the song playing and its lyrics."></picture></a>

<p align="center">
  <img src="docs/images/card-music-en.webp" width="49%" alt="Music that fills the screen: the artwork sets the colors, the lyrics follow the song.">
  <img src="docs/images/card-day-en.webp" width="49%" alt="Your day at a glance: the rain on its way and your next events, read from Calendar.">
  <img src="docs/images/card-outage-en.webp" width="49%" alt="A site goes down, you see it: it takes the large slot, with the error, until it's back.">
  <img src="docs/images/card-home-en.webp" width="49%" alt="Your home, within reach: Home Assistant lights and plugs. For now you build the plugin yourself.">
  <img src="docs/images/card-screens-en.webp" width="49%" alt="Any screen, filled: wide or tall, the wall takes the shape of the screen.">
  <a href="docs/plugins.en.md"><img src="docs/images/card-plugins-en.webp" width="49%" alt="Your own card, a few lines: any program prints a small JSON answer, Muro draws it."></a>
</p>

Muro is built with SwiftUI. It was designed for a 5-inch, 1280 × 720 display viewed up close, and takes the shape of wider or taller screens. It runs on your Mac: no account, no ads, no analytics.

This version downloads and works without paying. If it's useful to you, you can buy me a coffee.

<p><a href="https://muro.atelier-sam.fr/#cafe"><img src="docs/images/coffee-en.webp" height="40" alt="Buy me a coffee"></a></p>

## What it shows

- **Music**: whatever is playing on this Mac, with artwork, controls, and synced lyrics when they exist. It goes full screen when nothing else needs you. With the Spotify app on your Mac, you also get the volume, with no account to connect.
- **Events**: from the Calendar app, or from a private iCal address. Read only.
- **Weather**: from [MET Norway](https://www.met.no/en), no account needed.
- **Services**: HTTP and TCP checks from your Mac, with notifications on the Mac or through Telegram.
- **Home**: devices exposed by a plugin. The Home Assistant one is not in the library yet: you build it from the [example](plugin-sdk/exemples/home-assistant).
- **Your own plugins**: a script, a file, a web address, or a sandboxed WebAssembly module.

You arrange the cards directly on the wall. When something breaks, its card takes the large slot until it's fixed.

The app follows your Mac's language: French if that's your first language, English otherwise. Some technical messages for plugin authors are still in French.

## Install

You need a Mac with Apple silicon and macOS 14 or later.

1. Download `Muro-x.y.z.zip` from the [latest release](../../releases/latest) and unzip it.
2. Drag Muro to Applications and open it.
3. Move its window to your small screen and make it full screen. Muro goes back there by itself next time; you can pick another screen in **Settings › General**.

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
alias muro-plugin="/Applications/Muro.app/Contents/Helpers/muro-plugin"
muro-plugin init ~/my-plugins/clock --template python
muro-plugin run ~/my-plugins/clock
muro-plugin install ~/my-plugins/clock
```

The tool comes with Muro. An AI agent can use it too: `claude mcp add muro -- /Applications/Muro.app/Contents/Helpers/muro-plugin mcp`.

Start with [Write a plugin](docs/plugins.en.md). The full contract is in [docs/plugins.md](docs/plugins.md), in French for now. Examples are in [plugin-sdk/exemples](plugin-sdk/exemples).

## Privacy

Tokens are stored in the macOS keychain. There is no tracking. Here is everything the app contacts:

- **Lyrics, only if you say yes:** for each new track, the title and artist go to [LRCLIB](https://lrclib.net), with the album and duration when a first search finds nothing suitable. For a Spotify track, its ID is also used to look for lyrics in the [AMLL database](https://github.com/amll-dev/amll-ttml-db) on GitHub. You can change your mind in Settings › Plugins › Music.
- **Artwork:** with the Spotify app, the cover of the current track is downloaded from Spotify's servers.
- **Weather:** [MET Norway](https://www.met.no/en) gets your town's position, to within a kilometer. Town names are looked up on your Mac, in a list from [GeoNames](https://www.geonames.org/).
- **Plugins:** once a day, the list of plugins from `muro.atelier-sam.fr`. That list also stops a plugin that turned out to be dangerous. Nothing about you is sent.
- **Updates:** GitHub, once a day, if you agree to it.
- **Services:** the ones you list. To tell a service outage from a network outage, the app also checks that `1.1.1.1` can be reached; you can change this address in `services.yaml`.
- **What you set up:** your iCal address, Telegram, and the sites your plugins declare.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and [how we talk to each other](CODE_OF_CONDUCT.md). To report a vulnerability, see [SECURITY.md](SECURITY.md).

## License

The app is under the [Elastic License 2.0](LICENSE): you can read, change, build and share the code, but you can't remove or bypass the license key, or offer Muro as a hosted service. The plugin tools (`plugin-sdk/`, `docs/`) are under the [Apache License 2.0](plugin-sdk/LICENSE): your plugins are yours.

See [NOTICE](NOTICE) for the fonts and components by other authors.
