# Writing a Muro plugin

Muro is a wall display for macOS. A plugin gives it data; Muro draws the card, places it and decides when to read it. A
plugin never draws, never chooses its place and never runs before the person approves it in the app.

A plugin is a folder named after its `id`, with a `plugin.json` and usually one script.

## Steps

1. `create_plugin` writes a plugin that works, with sample data.
2. Edit its files yourself. Replace the sample data with the real value.
3. `validate_plugin` checks the manifest. `run_plugin` runs it and says what Muro understands. `render_plugin` shows the card.
4. `install_plugin` copies it to Muro. Then tell the person to open Settings > Plugins, choose "Reload the folder", read what
   the plugin will do and approve it. You can't approve it for them.

After any change to an installed plugin, raise `version` and install it again with `replace`. Muro suspends it until the
person approves the new version.

## plugin.json

Five fields are enough:

```json
{
  "id": "free-space",
  "name": "Free space",
  "version": "0.1.0",
  "component": "stat",
  "transport": { "type": "exec", "argv": ["/usr/bin/python3", "{folder}/plugin.py"] }
}
```

Optional fields:

- `schema`: `1` (default) or `2`. Settings, secrets, commands, wasm and the detailed card need `2`, or they are ignored.
- `sizes`: the sizes you support, preferred one first. Default: all the component's sizes.
- `refresh_s`: seconds between two reads, 10 to 86400. Default: 300.
- `allowed_actions`: what an answer may offer to open:
  `[{ "type": "url", "schemes": ["https"], "hosts": ["example.com"] }, { "type": "app", "ids": ["com.apple.Notes"] }]`.

`id`: lowercase letters, digits and hyphens. `version`: strict SemVer. `{folder}` is the plugin's folder.

Sizes, in wall slots: `small` 1x1, `medium` 2x1, `wide` 3x1, `tall` 2x2, `large` 3x2, `full` 5x2. `list` and `text` can't be
`small`.

## Where the data comes from

- `exec`: `{ "type": "exec", "argv": [...] }`. An executable from the plugin's folder (`{folder}/tool`), or an interpreter
  followed by a script from that folder. No shell as `argv[0]`. The program prints one JSON answer within 10 seconds, with only
  `PATH` and `HOME` in its environment. A script's first line must name the interpreter's full path, never `/usr/bin/env`.
- `file`: `{ "type": "file", "path": "{folder}/response.json" }`. Another program keeps the file up to date.
- `http`: `{ "type": "http", "url": "https://example.com/state.json" }`. Muro makes the GET request. The address must return a
  Muro answer, not any JSON. Redirects aren't followed.
- `wasm` (schema 2): a sandboxed WebAssembly module, written in Rust with the SDK in Muro's repository.

To read a public API, use `exec` with Python and `urllib.request`, and set a timeout below 10 seconds.

## The answer

```json
{ "schema": 1, "status": "ok", "data": { "value": "42", "unit": "GB", "label": "Free space" } }
```

- `schema` and `status` are required. `status`: `ok`, `warn`, `fail` or `unknown`.
- `generated_at_epoch`: when the value was measured, in seconds since 1970. An `exec` plugin may leave it out (it means now).
  `file` and `http` must write it, or an old value would look new. After three refreshes without a newer answer, Muro greys
  the card out.
- Say `unknown` when you don't know. Never send an old or invented value as if it were real.

`data` depends on `component`. Text that is too long is cut (lengths in brackets):

- `stat`: `value` (string, 12, required), `unit` (8), `label` (32), `detail` (64), `trend`: `up`, `down` or `flat`.
- `gauge`: `value` (number, required), `min` (0), `max` (100), `label` (32), `unit` (8), `text` (16).
- `status`: `title` (40, required), `message` (80).
- `list`: `title` (40), `lines` (12 at most, required): `text` (48, required), `value` (16), `status`.
- `text`: `title` (40), `text` (280, required, line breaks kept).

`actions` (5 at most) shows buttons: `{ "type": "url", "label": "Open", "url": "https://example.com" }` or
`{ "type": "app", "label": "Notes", "id": "com.apple.Notes" }`. The manifest must allow them.

## Settings, secrets and commands (schema 2)

```json
{
  "schema": 2,
  "id": "lamp",
  "name": "Lamp",
  "version": "0.1.0",
  "component": "status",
  "transport": {
    "type": "http",
    "url": "http://{setting.server}/state",
    "headers": { "Authorization": "Bearer {secret.token}" }
  },
  "settings": [{ "key": "server", "type": "address", "label": "Server", "required": true }],
  "secrets": [{
    "name": "token", "label": "Access token", "hosts": "setting:server",
    "help": "Open the lamp's page, then Security, and create a token."
  }],
  "commands": [{
    "id": "toggle", "label": "Toggle", "method": "POST",
    "url": "http://{setting.server}/toggle",
    "body": { "id": 1 },
    "headers": { "Authorization": "Bearer {secret.token}" }
  }]
}
```

- `settings` (12 at most): `type` is `text`, `number`, `boolean`, `choice` (with `choices`) or `address` (a site the person
  enters, never with a `default`). An `exec` plugin reads them on standard input, as
  `{"exemplaire": "principal", "reglages": {"<key>": <value>}, "schema": 2}`; these three input names are in French.
- `secrets` (4 at most): the person types the value in Muro, which keeps it in the Keychain and only puts it in the headers of
  requests to `hosts` (a list of sites, or `setting:<key>`). The plugin never sees it, and an `exec` plugin can't use one.
  Never write a token in a file, and never ask the person for one.
- `help`, on a setting or a secret: one plain sentence, 200 characters at most, shown under the field. Say exactly where to find
  what to type. Write one for every secret the person pastes.
- `commands` (12 at most): a POST or PUT request Muro sends when the person taps the button. The answer shows the button with
  `{ "type": "command", "id": "toggle" }` in `actions`. `parameters` takes one value from a gesture:
  `{ "level": { "type": "integer", "min": 0, "max": 100, "step": 5 } }`, written `{value.level}` in `body`.
- `{setting.server.origin}` is the protocol and the site of an `address` setting, at the start of a `url`. Prefer it to
  `http://{setting.server}`: the person may write `https://`, and Muro never sends a token over `http` when they did.
- One command for every device of a family: declare `"domains": ["light"]` and write `"entity_id": "{element.entity}"` at the
  root of `body`, once. Muro fills it with the `entity` of the rich control the person touched, and sends nothing if its family
  isn't listed. Families: light, switch, input_boolean, cover, climate, fan, lock, media_player, scene, script, vacuum,
  input_select, select. Ask for the ones you need only.
- With `domains`, the request has one target. The `url` is `/api/services/<family>/<service>`, with a declared family, never
  `homeassistant`. The rest of `body` holds no `area_id`, `device_id`, `label_id`, `floor_id`, `target` or other `entity_id`,
  and no text or key that looks like an entity, such as `lock.front_door`.
- Muro asks for confirmation before any command that reaches a `lock` or a `cover`. Add `"confirm": true` to an `action` that
  opens your home another way: a script, a scene or a plug wired to a lock.
- `reads` (4 at most, `wasm` only): requests written in advance, `{ "id", "method": "GET" or "POST", "url", "body", "headers" }`.
  The module asks for one with `http::lire("<id>")`. `body` is fixed and the person sees it before approving. A read runs without
  a tap: never use it to change something. A `url` under `/api/services/` is refused, and each POST read is sent once per render.
- No `url` in the manifest may contain `..`.

## The detailed card (schema 2)

`card`, next to `data`, is what a tap on the tile opens:

```json
"card": {
  "sentence": { "text": "Backup done at", "accent": "04:41" },
  "columns": [{ "title": "Disks", "blocks": [
    { "type": "list", "lines": [{ "title": "Main", "note": "1.2 TB free", "status": "ok" }] }
  ] }],
  "footer": [{ "type": "bars", "values": [12, 40, null], "labels": ["Mon", "Tue", "Wed"], "highlighted": 1 }]
}
```

- `columns` (3 at most): `title` (24), `subtitle`, `icon`, `blocks` of type `list`, `slots` or `sentence`.
- `footer` (3 at most): blocks of type `bars` (`values`, `labels`, `caption`), `figures`
  (`"figures": [{ "value": "3", "label": "Alerts" }]`) or `sentence`.
- A block that isn't written correctly is left out, and the card says so.

## Rules

- French and English keys are both accepted. Writing the same key in both languages in one object is refused.
- An unknown field is ignored, so check your spelling when something doesn't show.
- An `exec` plugin runs with the person's permissions, without a sandbox: read only what it needs, change nothing.
