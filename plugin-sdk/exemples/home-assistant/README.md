# Home Assistant

Shows your home on the wall, room by room, and controls it: lights, plugs, fans, blinds, thermostats, locks, players and scenes. You don't have to list your devices.

## Set it up

1. In Home Assistant, open your profile, then **Security**, and create a **long-lived access token**. Use an administrator account.
2. In Muro's settings, add the plugin and enter your address, such as `homeassistant.local:8123` or `https://home.example.org`, and the token.

Without `http://` or `https://`, Muro uses `https`, except for a local address.

| Setting | What it does |
|---|---|
| Home Assistant address | Where your server answers |
| Rooms to show | Names separated by commas, in the order you want. Empty shows every room |
| Read rooms | Turn it off if your account isn't an administrator |

Home Assistant only tells an administrator which room a device is in. With **Read rooms** off, the plugin works with any account, but without rooms, and it can't tell which devices you've hidden. It doesn't switch by itself: Home Assistant counts each refusal as a failed login, and may block your Mac.

## What it shows

- What needs a look comes first: lights that are on, an open garage door, an unlocked door. Then the order of your rooms.
- 24 tiles at most. The title counts the others.
- One tile per room for temperature and humidity. If a room has several sensors, the first one is used: hide the others in Home Assistant.
- Players appear while they play or are paused.
- Locks, garage doors and gates always ask for confirmation. For a blind or a garage door, you can tell Muro to stop asking.
- Thermostats can be set in degrees Celsius, from 5 to 35.

Hide a device in Home Assistant to remove it from the wall. Diagnostic entities can't be recognised.

## What it can reach

The token is stored in the macOS keychain, and Muro only sends it to your server. The plugin never sees it. Its two reads are written in `plugin.json`, and you can check them before you approve it. A tap acts on the device you touched, if it belongs to one of the listed families.

## Build it

From the `plugin-sdk` folder:

```sh
cargo build --release -p dashboard-plugin-cli
target/release/dashboard-plugin build exemples/home-assistant
target/release/dashboard-plugin run exemples/home-assistant --reglage server=ha.local:8123 --reponses exemples/home-assistant/essai/reponses.json
target/release/dashboard-plugin install exemples/home-assistant
```

The `run` line uses a made-up home, without a network.
