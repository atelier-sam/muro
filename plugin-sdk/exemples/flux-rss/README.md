# RSS feed

A `wasm` plugin that lists the latest items of an RSS or Atom feed. It can only read the site you enter.

From the `plugin-sdk` folder:

```sh
target/release/dashboard-plugin build exemples/flux-rss
```

Copy `plugin.json` and `flux-rss.wasm` to `~/Library/Application Support/Muro/plugins/flux-rss`. Then set the feed's site (`example.com`), its path (`/feed.xml`) and the number of items in Muro's settings.
