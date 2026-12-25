# Write a plugin for Muro

A plugin gives Muro data. Muro draws it, places it and decides when to read it. This page is enough to write your first one; the full contract is in [plugins.md](plugins.md), in French.

## The tool

Muro comes with `muro-plugin`, which creates, checks, runs, previews and installs plugins. You don't need Rust. To type its name alone:

```sh
alias muro-plugin="/Applications/Muro.app/Contents/Helpers/muro-plugin"
```

Its messages are in French on a French system and in English everywhere else. `--lang en` or `--lang fr` overrides this.

## Your first plugin

```sh
muro-plugin init ~/my-plugins/free-space --template python --name "Free space"
```

This writes two files that already work. `plugin.json`:

```json
{
  "id": "free-space",
  "name": "Free space",
  "version": "0.1.0",
  "component": "stat",
  "transport": { "type": "exec", "argv": ["/usr/bin/python3", "{folder}/plugin.py"] }
}
```

In `plugin.py`, replace the sample data:

```python
#!/usr/bin/python3
import json
import shutil

free = shutil.disk_usage("/").free / 1e9
print(json.dumps({
    "schema": 1,
    "status": "warn" if free < 20 else "ok",
    "data": {"value": f"{free:.0f}", "unit": "GB", "label": "Free space"},
}))
```

Then check it, look at it and install it:

```sh
muro-plugin run ~/my-plugins/free-space
muro-plugin render ~/my-plugins/free-space --output card.png
muro-plugin install ~/my-plugins/free-space
```

`install` copies the plugin; it doesn't approve it. In Muro, open **Settings › Plugins** and choose **Reload the folder**. Read what the plugin will do, approve it, and place its card in **Settings › Layout**.

`/usr/bin/python3` comes with Apple's command line tools (`xcode-select --install`). `--template shell` needs nothing, and `--template file` writes a JSON file that a script keeps up to date.

## With an AI agent

`muro-plugin mcp` is an [MCP](https://modelcontextprotocol.io) server on standard input and output. It gives an agent the guide and the tools to create, check, run, preview and install a plugin.

Claude Code:

```sh
claude mcp add --scope user muro -- /Applications/Muro.app/Contents/Helpers/muro-plugin mcp
```

Codex:

```sh
codex mcp add muro -- /Applications/Muro.app/Contents/Helpers/muro-plugin mcp
```

Then ask, for example: "Make a Muro plugin that shows how many days are left before my holiday on July 12."

| Tool | What it does |
|---|---|
| `guide` | Returns the guide |
| `create_plugin` | Writes a working plugin in the folder you name |
| `validate_plugin` | Checks the manifest, and an answer if you give one |
| `run_plugin` | Runs the plugin once, on your Mac |
| `render_plugin` | Returns an image of the card |
| `install_plugin` | Copies the plugin to Muro's folder |
| `list_plugins` | Lists the plugins in that folder |

The server can't approve a plugin: only you can, in the app. It never reads a token, and only writes in the folder you name and in Muro's plugins folder. `run_plugin` runs the plugin's program with your permissions.

## The manifest

| Field | Meaning |
|---|---|
| `id` | Lowercase letters, digits and hyphens, 40 characters at most. Also the folder's name. |
| `name` | The name people see, 40 characters at most. |
| `translated_name` | The name in the other language, if it differs. The library only shows names written in the manifest. Installed from the library, a plugin has the name in the app's language everywhere; added by hand, it has `name`. |
| `version` | Strict [SemVer](https://semver.org), such as `0.1.0`. |
| `component` | What to draw: `stat`, `gauge`, `status`, `list` or `text`. |
| `transport` | Where the data comes from. |
| `schema` | Optional, `1` by default. `2` adds settings, tokens, commands, the detailed card and `wasm`. |
| `sizes` | Optional. The sizes your plugin supports, preferred one first. By default, all the component's sizes. |
| `refresh_s` | Optional. Seconds between two reads, from 10 to 86400; 300 by default. |
| `allowed_actions` | Optional. The addresses and apps your plugin may offer to open. |

`{folder}` stands for the plugin's folder.

The contract was first written in French, and every key also has its French name (`nom`, `composant`, `donnees`…). Both work, for good, and you can mix them. Writing the same key in both languages in one object is refused. The full table is at the [end of this page](#key-names).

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
- **`file`** reads a file that another program keeps up to date: `{ "type": "file", "path": "{folder}/response.json" }`.
- **`http`** reads a web address with a GET request. Redirects aren't followed.
- **`wasm`** (`"schema": 2`) runs a WebAssembly module in a sandbox. It can only read the sites it declares or the ones the person enters.

`exec` programs run with the person's own permissions, without a sandbox. If you share your plugin, prefer `wasm`.

### Reads written in the manifest

Some servers only answer a question sent with `POST`. A `wasm` module can't write that request itself: a read would become an action nobody approved. The manifest writes it, and the module asks for it by name, with `http::lire("home")` in Rust.

```json
"reads": [{
  "id": "home", "method": "POST",
  "url": "{setting.server.origin}/api/template",
  "body": { "template": "{{ states | count }}" },
  "headers": { "Authorization": "Bearer {secret.token}" }
}]
```

Four reads at most. `body` is fixed: 8 KB at most, no `{setting.…}`, and only with `POST`. The approval screen shows it. A read runs at each refresh, without a tap, so never put an action there: an address under `/api/services/` is refused, a `POST` read under `/api/` can only ask `/api/template`, the `X-Original-URL` and `X-Rewrite-URL` headers are refused, and each `POST` read is sent once per render.

## Help under a field

A setting and a token accept `help`: one sentence that says where to find what to type.

```json
"secrets": [{ "name": "token", "label": "API key", "hosts": "setting:server",
              "help": "Open your profile, then Security, and create a key." }]
```

One line of plain text, 200 characters at most. Links aren't clickable. It shows under the field, and an error takes its place. It never appears on the approval screen: it is your word, not Muro's. `validate` suggests adding one to each token the person has to paste. Muro 0.1.2 ignores this key, and the plugin still works.

## A server chosen by the person

A setting of type `address` accepts `nas.local:8123`, `http://…` or `https://…`.

- `{setting.server}` is the site alone.
- `{setting.server.origin}` is the protocol and the site, at the start of an address. If the person writes no protocol, Muro uses `https`, except for a private address, `localhost` or a `.local` name, where it uses `http`.

A token stays tied to the address it was entered for: if the person changes the protocol, the host or the port, Muro asks for the token again and never sends the old one to the new address. A token entered for an `https` server is never sent over `http`. The form and the approval screen say when a token will travel without encryption.

No address in a manifest may contain `..`.

## Commands on the touched device

One command can act on every device of a family your answer shows:

```json
{ "id": "toggle", "label": "Toggle", "method": "POST",
  "url": "{setting.server.origin}/api/services/light/toggle",
  "domains": ["light"],
  "body": { "entity_id": "{element.entity}" },
  "headers": { "Authorization": "Bearer {secret.token}" } }
```

- `domains` lists one to eight families: `light`, `switch`, `input_boolean`, `cover`, `climate`, `fan`, `lock`, `media_player`, `scene`, `script`, `vacuum`, `input_select`, `select`. Adding one asks the person for a new approval.
- `{element.entity}` is the `entity` of the rich control the person touched. It works only in `body`, alone in its string, and only with `domains`.
- The request has one target. `"entity_id": "{element.entity}"` sits at the root of `body`, once. The rest of `body` holds no `entity_id`, `area_id`, `device_id`, `label_id`, `floor_id` or `target`, and no text or key shaped like an entity (`lock.front_door`, but also `song.mp3`).
- The address is exactly `/api/services/<family>/<service>`, with a declared family. `homeassistant` isn't one: to toggle five families, write five commands. A plugin can have twelve.
- A script only has `turn_on`, `turn_off` and `toggle`: `script/open_door` would run that script, whatever was touched. `reload` is refused for every family.
- Muro sends nothing if the entity is misspelled, belongs to another family, or is no longer in the plugin's latest answer.

### When Muro asks for confirmation

Under `/api/` (Home Assistant), Muro asks for confirmation unless it can prove the command is harmless. It judges the request about to be sent, settings filled in, whatever the plugin says. A command is sent without a question when all of this is true:

- The address is exactly `/api/services/<family>/<service>`, written out in the manifest: no setting in the path, no `%`, no `//`, no query except `?return_response`.
- The service isn't `reload` or `play_media` (an Alexa speaker obeys the sentence it is sent).
- Every header is `Authorization`, `Accept`, `Accept-Language`, or a token alone with at most one word before it (`Bearer {secret.token}`).
- For `light`, `fan`, `climate`, `humidifier` and `media_player`, the target can be anything in that family: one entity, a list, a group, a room, `all`, a setting. `body` names no device of another family.
- For `switch`, `scene`, `input_boolean`, `input_number`, `input_select`, `number`, `select` and `vacuum`, `"entity_id"`, at the root of `body`, is one entity of that family: the touched device, or one written out in the manifest. With `{setting.…}`, Muro asks, and the person can tick "Don't ask again".

Everything else asks: scripts, webhooks, events, the assistant, several plugs at once, `homeassistant.*`, `button`, `valve`, `mqtt.publish`.

- A `lock` or an `alarm_control_panel` is confirmed every time, on any server, even when only a header names it.
- A `cover` is confirmed on any server too.

The question states the facts first, taken from the request: the verb of the service being sent ("Unlock?"), the real entity, the address, the filled-in body, and headers Muro doesn't know. Your button label and the name you give the device come after, on their own line, without quotation marks. When Muro doesn't know the verb, the title is "Send this command?" and the question says so.

"Don't ask again" remembers one of two things:

- The server, the service and the entity, when the command targets one entity and nothing else. Closing the garage doesn't cover opening it. The rest of `body` isn't part of it: remembering `cover/set_cover_position` covers every position.
- The exact command, byte for byte, for `play_media`, `button/press`, `input_button/press`, and for a server under `/api/` whose address isn't a Home Assistant route (a Hue bridge).

It is never offered for locks, alarms, scripts, automations, webhooks, the assistant, events or unknown services. The plugin's page takes it back, and so does an update that adds a capability.

The approval screen says, for each command, "The app will ask you first." or "Sent as soon as you tap, with no other question."

This rule doesn't cover a plug, a scene, a helper, a number or an option list (`switch`, `scene`, `input_boolean`, `input_number`, `input_select`, `number`, `select`) that operates a lock, directly or through an automation: Muro can't know what they open. Show those as an `action` with `"confirm": true`. It doesn't cover a relay outside `/api/`, or a `GET` read of a webhook you opened to `GET`.

`home-assistant`, in the examples, uses all three.

## The answer

```json
{ "schema": 1, "status": "ok", "data": { "value": "42", "unit": "GB", "label": "Free space" } }
```

`schema` and `status` are required. `status` is `ok`, `warn`, `fail` or `unknown`.

`generated_at_epoch` says when the value was measured, in seconds since 1970. An `exec` plugin can leave it out: it means now. `file` and `http` must write it, or an old value would look new.

`data` depends on the component:

| Component | Fields |
|---|---|
| `stat` | `value` (required), `unit`, `label`, `detail`, `trend` (`up`, `down` or `flat`) |
| `gauge` | `value` (a number, required), `min`, `max`, `label`, `unit`, `text` |
| `status` | `title` (required), `message` |
| `list` | `title`, `lines`: up to 12 lines with `text` (required), `value`, `status` |
| `text` | `title`, `text` (required) |

Text that is too long is cut. An answer over 256 KB is refused. Say `unknown` when you don't know: never send an old value as if it were new.

## Approval

A plugin that hasn't been approved is never run or read. Approving it records a fingerprint of its manifest and program. The screen shows each command and read in full: address, headers, body, and what is sent when a setting is left empty. Any change suspends the plugin until the person approves it again, so raise `version` with each release.

A plugin can't choose its place on the wall. It can only take over the wall during a failure if the person allowed it.

## Check your work

- `validate` checks the manifest, and an answer with `--response file.json`.
- `run` starts the plugin the way Muro does and tells you how its answer is understood.
- `render` draws the card with the installed app: `--size medium --theme dark`.
- `install` checks the plugin, then copies it. `--force` replaces the installed version.

To write a `wasm` plugin, you need Rust: `rustup target add wasm32-unknown-unknown`, then `muro-plugin init my-plugin --template rust`. The new folder takes the kit from Muro's public repository, by a tag, and holds an MIT license, which you can change.

## Publish in the library

Anyone can submit a plugin, with a GitHub account. There is no Muro account and nothing to buy. You submit it from the "Submit a plugin" page on the Muro website, which opens the form.

1. Write a `wasm` plugin: the library publishes nothing else.
2. Fill in `publication.toml`, and keep sample data in `exemple.json`, never your own: everyone will see it. Images aren't accepted: your card is drawn from this answer in every size you declare, so it has to fill each one.
3. Run `muro-plugin build .`, then `muro-plugin catalogue verifier .`. It checks the presentation and lists what your plugin will ask for. `muro-plugin build . --locked` builds like the robot: from scratch, with the exact versions in `Cargo.lock`. It won't start if a `target` folder already exists.
4. Push the code to a public repository, `Cargo.lock` included, with a tag for the version. Then give the form the repository address and the version. Everything else is read from the plugin.

The built module doesn't carry the paths of your machine, so it doesn't carry your user name, even when you take the kit from a folder. One exception: a path your own code writes, for example with `env!("CARGO_MANIFEST_DIR")`.

The robot checks the whole repository, not just the plugin's folder. Anywhere in it, it refuses `build.rs`, a `build` key in a `Cargo.toml`, `.cargo`, `rust-toolchain`, a submodule, a symbolic link that leaves the repository, a `target` folder shipped with the code, and a dependency that comes from neither crates.io nor Muro's kit. It also refuses a second `Cargo.lock`, a second `[workspace]` table, `workspace.exclude`, a key of `[package]` or `[workspace]` it doesn't know, and a `.gitattributes` that carries `working-tree-encoding`, `filter`, `ident` or `eol`: the fetched code is, byte for byte, the code of the commit. The plugin's folder is written with unaccented letters, digits, `.`, `_` and `-`. One repository holds one plugin, 5,000 files and 50 MiB at most.

```toml
type = "carte"        # carte (a card), or source_musique for a music source
categorie = "infos"   # maison (home), musique (music), infos (news), mac, travail (work) or autre (other)

[nom]                 # 30 characters at most; both are in plugin.json (name, and translated_name if they differ)
fr = "Flux RSS"
en = "RSS feed"

[description]         # one plain sentence each, 80 characters at most
fr = "Les titres d'un site."
en = "Headlines from a site."

[mots_cles]           # keywords: 3 to 6 in each language, 24 characters at most
fr = ["actualités", "journal", "rss"]
en = ["news", "headlines", "rss"]

[nouveautes]          # what this version brings, one line each, 120 characters at most
fr = "Lit aussi Atom."
en = "Reads Atom too."
```

A name takes Latin letters (accents included, each written as a single character), digits, spaces and common punctuation. Anything else is refused, and the message says which character. The two names must be exactly the ones in `plugin.json`: a `translated_name` you don't use here is refused.

What the answer needs, by size (`small` needs nothing more):

| Component | `medium` | `wide` | `tall`, `large` | `full` |
|---|---|---|---|---|
| `stat` | `label` | and `detail` | and `detail` | and `detail` |
| `gauge` | `label` | `label` | and `text` | and `text` |
| `status` | `message` | `message` | `message` | `message` |
| `text` | – | – | `title` | `title` |
| `list` | 3 lines | 4 lines | 6 lines | 8 lines |

What happens next:

- **A robot checks every version.** It builds the module from your code on two fresh machines, which must give the same one, validates the manifest, looks for known vulnerabilities in the dependencies and runs the plugin in the sandbox. It posts the result on your request, with the reason if it refuses.
- **A person reads** every first version, and every version that changes what the plugin can do (a site, a token, a command), its author, its repository, its name, its settings or the label of a token.
- **Your name must be told apart from the others**: case, accents and spaces don't count, `I`, `l` and `1` are the same, and so are `O` and `0`.
- **An update that changes none of that** comes out after the checks and a 48-hour wait: a stolen account is usually noticed before that.
- **A version can be withdrawn.** The app then stops it and says why. A fixed version is submitted like any other.

The limit to know before you install: an accepted plugin stays in the sandbox, but it can still show wrong information, or send what you typed into it to the sites it declares. That's why the app shows those sites and asks first.

A `muro://plugin/<id>` link opens the plugin's page in the app, downloads the module and checks it, then stops and asks. It never installs or approves anything.

## Examples

Each folder has its own instructions.

| Folder in `plugin-sdk/exemples` | Shows |
|---|---|
| `stat-rust` | An `exec` plugin written in Rust |
| `disque-fichier` | A gauge read from a file |
| `flux-rss` | A `wasm` plugin with settings |
| `home-assistant` | A whole home: a read written in the manifest, commands on the touched device |
| `themes` | Colour themes |
| `gabarits-musique` | A layout for the music tile |

## Key names

English = French. A key that isn't listed is the same in both languages. The names inside the `body` of a command or a read belong to the server that receives it: they are never translated.

| Where | Keys |
|---|---|
| `plugin.json` | `name` = `nom`, `translated_name` = `nom_traduit`, `component` = `composant`, `sizes` = `formes`, `refresh_s` = `relecture_s`, `allowed_actions` = `actions_autorisees`, `settings` = `reglages`, `commands` = `commandes`, `reads` = `lectures`, `subscription` = `abonnement`, `connectors` = `connecteurs`, `choreography` = `choregraphie` |
| `transport` | `path` = `chemin`, `hosts` = `hotes`, `headers` = `entetes` |
| `allowed_actions` | `schemes` = `schemas`, `hosts` = `hotes` |
| `settings` | `key` = `cle`, `label` = `libelle`, `required` = `requis`, `choices` = `choix`, `default` = `defaut`, `help` = `aide` |
| `secrets` | `name` = `nom`, `label` = `libelle`, `hosts` = `hotes`, `help` = `aide` |
| `secrets.oauth2` | `authorization` = `autorisation`, `token` = `jeton`, `scopes` = `portees` |
| `commands` | `label` = `libelle`, `method` = `methode`, `body` = `corps`, `parameters` = `parametres`, `domains` = `domaines`, `headers` = `entetes` |
| `reads` | `method` = `methode`, `body` = `corps`, `headers` = `entetes` |
| `commands.parameters` | `step` = `pas` |
| `subscription` | `host` = `hote`, `secure` = `securise`, `attributes` = `attributs` |
| `points` | `provides` = `remplit`, `reads` = `lit`, `controls` = `commande` |
| `choreography` | `play` = `lecture` |
| The answer | `data` = `donnees`, `rich_controls` = `commandes_riches`, `music` = `musique`, `card` = `carte` |
| `data` | `value` = `valeur`, `unit` = `unite`, `label` = `libelle`, `trend` = `tendance`, `text` = `texte`, `title` = `titre`, `lines` = `lignes` |
| `data.lines` | `text` = `texte`, `value` = `valeur`, `status` = `statut`, `slots` = `places` |
| `actions` | `gesture` = `geste` |
| `music` | `playback` = `lecture` |
| `music.playback` | `title` = `titre`, `artist` = `artiste`, `playing` = `en_lecture`, `duration_s` = `duree_s`, `artwork` = `pochette`, `key` = `cle` |
| `card` | `sentence` = `phrase`, `timeline` = `frise`, `columns` = `colonnes`, `footer` = `pied` |
| `card.timeline` | `start` = `debut`, `end` = `fin`, `now` = `maintenant`, `tracks` = `rails` |
| `card.timeline.tracks` | `label` = `libelle`, `spans` = `plages` |
| `card.timeline.tracks.spans` | `start` = `debut`, `end` = `fin`, `kind` = `nature`, `label` = `libelle` |
| `card.columns` | `title` = `titre`, `subtitle` = `sous_titre`, `icon` = `icone`, `blocks` = `pieces` |
| `card` blocks | `title` = `titre`, `text` = `texte`, `ending` = `suite`, `status` = `statut`, `slots` = `places`, `lines` = `lignes`, `others` = `autres`, `footer` = `pied`, `values` = `valeurs`, `labels` = `libelles`, `highlighted` = `surlignee`, `caption` = `legende`, `figures` = `chiffres` |
| `slots` | `key` = `cle`, `state` = `etat`, `title` = `titre`, `note` = `precision`, `duration` = `duree`, `icon` = `icone`, `short` = `courte` |
| `card` list `lines` | `key` = `cle`, `rank` = `rang`, `icon` = `icone`, `title` = `titre`, `note` = `precision`, `tags` = `etiquettes`, `duration` = `duree`, `status` = `statut` |
| `details`, `figures` | `label` = `libelle`, `value` = `valeur` |
| `rich_controls` | `component` = `composant`, `label` = `libelle`, `room` = `piece`, `variants` = `variantes`, `state` = `etat`, `toggle` = `basculer`, `set` = `regler`, `entity` = `entite`, `icon` = `icone`, `buttons` = `boutons`, `controls` = `controles` |
| `rich_controls.state` | `on` = `allume`, `level` = `niveau`, `tint` = `teinte`, `text` = `texte`, `value` = `valeur`, `unit` = `unite`, `target` = `consigne`, `measured` = `mesure`, `opening` = `ouverture` |
| `rich_controls.buttons` | `command` = `commande`, `members` = `membres`, `colors` = `couleurs` |
| `rich_controls.controls` | `command` = `commande`, `active` = `actif`, `value` = `valeur`, `selected` = `choisi`, `confirm` = `confirmer` |

| Where | Words |
|---|---|
| `settings.type` | `text` = `texte`, `number` = `nombre`, `boolean` = `booleen`, `choice` = `choix`, `address` = `adresse` |
| `parameters.type` | `integer` = `entier` |
| `points` names | `music.source@1` = `musique.source@1` |
| `choreography` effects | `wake` = `eveil`, `rise` = `releve`, `doze` = `assoupissement`, `freeze` = `figer`, `clear` = `effacer`, `none` = `aucun` |
| `data.trend` | `up` = `hausse`, `down` = `baisse`, `flat` = `stable` |
| `actions.type` | `command` = `commande`, `music` = `musique` |
| `actions.gesture` | `play` = `lecture`, `next` = `suivant`, `previous` = `precedent` |
| `spans.kind` | `uncertain` = `incertaine` |
| `card` block `type` | `slots` = `places`, `list` = `liste`, `sentence` = `phrase`, `bars` = `barres`, `figures` = `chiffres` |
| `slots.state` | `free` = `libre`, `taken` = `prise`, `watch` = `surveiller`, `down` = `panne`, `paused` = `suspendue`, `unknown` = `inconnue` |
| `card` list `tags` | `priority` = `priorite`, `short` = `court`, `paused` = `suspendu`, `long` = `longue`, `idle` = `a_vide`, `ready` = `pret`, `fairness` = `equite` |
| `rich_controls.component` | `dimmer` = `variateur`, `switch` = `interrupteur`, `shade` = `volet`, `accessory` = `accessoire` |
| `rich_controls.variants` | `fill` = `remplissage`, `detailed` = `detaillee`, `switch` = `interrupteur` |
| `rich_controls.state.tint` | `warning` = `alerte`, `active` = `actif`, `inactive` = `inactif` |
| `controls.type` | `toggle` = `bascule`, `value` = `valeur`, `choice` = `choix` |
| Placeholders | `{setting.` = `{reglage.`, `.origin}` = `.origine}`, `{value.` = `{valeur.`, `{element.entity}` = `{element.entite}` |
| Placeholder at the start of a path | `{folder}/` = `{dossier}/` |
| `hosts`, `host`: a setting | `setting:` = `adresse:` |

What an `exec` plugin receives on standard input keeps its French names: `exemplaire`, `reglages`, `evenement`, `musique`. A music source's commands also keep their identifiers: `lecture`, `pause`, `suivant`, `precedent`.
