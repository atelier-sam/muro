# Write a plugin for Muro

A plugin gives Muro data. Muro draws it, places it and decides when to read it. This page is enough to write your first one; the full contract is in [plugins.md](plugins.md), in French.

## Your first plugin

Create a folder named after the plugin's `id` in `~/Library/Application Support/Muro/plugins/`. Here, `free-space/`, with two files.

`plugin.json`:

```json
{
  "schema": 1,
  "id": "free-space",
  "nom": "Free space",
  "version": "0.1.0",
  "composant": "stat",
  "formes": ["small", "medium"],
  "transport": { "type": "exec", "argv": ["/usr/bin/python3", "{dossier}/free_space.py"] },
  "relecture_s": 300,
  "actions_autorisees": []
}
```

`free_space.py`:

```python
import json
import shutil
import time

free = shutil.disk_usage("/").free / 1e9
print(json.dumps({
    "schema": 1,
    "generated_at_epoch": int(time.time()),
    "status": "warn" if free < 20 else "ok",
    "donnees": {"valeur": f"{free:.0f}", "unite": "GB", "libelle": "Free space"},
}))
```

Then open **Settings › Plugins** and choose **Reload the folder**. Read what the plugin will do, approve it, and place its card in **Settings › Layout**.

## The manifest

Field names are in French; they are part of the contract.

| Field | Meaning |
|---|---|
| `schema` | `1` or `2`. Version 2 adds settings, tokens, commands and `wasm`. |
| `id` | Lowercase letters, digits and hyphens, 40 characters at most. Also the folder's name. |
| `nom` | The name people see, 40 characters at most. |
| `version` | Strict [SemVer](https://semver.org), such as `0.1.0`. |
| `composant` | What to draw: `stat`, `gauge`, `status`, `list` or `text`. |
| `formes` | The sizes your plugin supports, preferred one first. |
| `transport` | Where the data comes from. |
| `relecture_s` | Seconds between two reads, from 10 to 86400. |
| `actions_autorisees` | The addresses and apps your plugin may offer to open. |

`{dossier}` stands for the plugin's folder.

## Sizes

| Size | Slots | Components |
|---|---|---|
| `small` | 1 × 1 | `stat`, `gauge`, `status` |
| `medium` | 2 × 1 | all |
| `wide` | 3 × 1 | all |
| `tall` | 2 × 2 | all |
| `large` | 3 × 2 | all |
| `full` | 5 × 2 | all |

## Where the data comes from

- **`exec`** runs a program from the plugin's folder, or an interpreter followed by a script from that folder. Shell scripts given to a shell aren't accepted. The program has 10 seconds to print its answer.
- **`file`** reads a file that another program keeps up to date: `{ "type": "file", "chemin": "{dossier}/reponse.json" }`.
- **`http`** reads a web address with a GET request. Redirects aren't followed.
- **`wasm`** (`"schema": 2`) runs a WebAssembly module in a sandbox. It can only read the sites it declares or the ones the person enters.

`exec` programs run with the person's own permissions, without a sandbox. If you share your plugin, prefer `wasm`.

## The answer

`generated_at_epoch` and `status` are required. `status` is `ok`, `warn`, `fail` or `unknown`. `donnees` depends on the component:

| Component | Fields |
|---|---|
| `stat` | `valeur` (required), `unite`, `libelle`, `detail`, `tendance` (`hausse` for up, `baisse` for down, `stable`) |
| `gauge` | `valeur` (a number), `min`, `max`, `libelle`, `unite`, `texte` |
| `status` | `titre` (required), `message` |
| `list` | `titre`, `lignes`: up to 12 lines with `texte`, `valeur`, `statut` |
| `text` | `titre`, `texte` |

Text that is too long is cut. An answer over 256 KB is refused. Say `unknown` when you don't know: never send an old value as if it were new.

## Approval

A plugin that hasn't been approved is never run or read. Approving it records a fingerprint of its manifest and program. Any change suspends the plugin until the person approves it again, so raise `version` with each release.

A plugin can't choose its place on the wall. It can only take over the wall during a failure if the person allowed it.

## Check your work

```sh
cd plugin-sdk
cargo build --release -p dashboard-plugin-cli
target/release/dashboard-plugin validate path/to/free-space
target/release/dashboard-plugin run path/to/free-space
```

`validate` checks the manifest. `run` starts the plugin the way Muro does and tells you how its answer is understood. To write a plugin in Rust, start with `dashboard-plugin init`; the messages of this tool are in French for now.

## Examples

Each folder has its own instructions.

| Folder in `plugin-sdk/exemples` | Shows |
|---|---|
| `stat-rust` | An `exec` plugin written in Rust |
| `disque-fichier` | A gauge read from a file |
| `flux-rss` | A `wasm` plugin with settings |
| `home-assistant` | A `wasm` plugin with a token and commands |
| `themes` | Colour themes |
| `gabarits-musique` | A layout for the music tile |
