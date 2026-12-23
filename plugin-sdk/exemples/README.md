# Plugin examples

Each folder is complete. Install one by copying its plugin folder to `~/Library/Application Support/Muro/plugins/`, under the `id` written in its `plugin.json`. Then open **Settings › Plugins**, choose **Reload the folder** and approve it.

| Folder | Kind | Shows |
|---|---|---|
| [stat-rust](stat-rust) | `exec` | The Mac's load, from a small Rust program |
| [disque-fichier](disque-fichier) | `file` | Disk usage, from a file updated on a schedule |
| [flux-rss](flux-rss) | `wasm` | The latest items of an RSS or Atom feed |
| [home-assistant](home-assistant) | `wasm` | A lamp, a plug, a sensor and two scenes |
| [themes](themes) | data | Colour themes |
| [gabarits-musique](gabarits-musique) | data | A layout for the music tile |

The commands below use `dashboard-plugin`. Build it from the `plugin-sdk` folder with `cargo build --release -p dashboard-plugin-cli`; it lands in `target/release/`. `wasm` plugins also need `rustup target add wasm32-unknown-unknown`.
