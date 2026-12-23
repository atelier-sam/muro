# Home Assistant

A `wasm` plugin that shows a lamp, a plug and a sensor, and starts two scenes.

From the `plugin-sdk` folder:

```sh
target/release/dashboard-plugin build exemples/home-assistant
```

Copy `plugin.json` and `home-assistant.wasm` to `~/Library/Application Support/Muro/plugins/home-assistant`. Then enter in Muro's settings:

- your server, such as `homeassistant.local:8123`;
- the entities to show, such as `light.living_room`;
- a long-lived access token, created from your Home Assistant profile.

The token is stored in the macOS keychain. The module never sees it, and Muro only sends it to your server.

This example uses `http://`, so the token travels unencrypted on your network. If your server uses HTTPS, replace `http://` with `https://` in `plugin.json` and in the module's source.
