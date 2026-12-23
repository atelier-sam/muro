# Security

Please don't report a vulnerability in a public issue. Use **Report a vulnerability** in the repository's **Security** tab on GitHub. Reports in English or French are welcome.

Include the version, the steps to reproduce, and what an attacker could do. Remove your real tokens and addresses first.

Fixes are made for the latest version only.

## What Muro protects

- Tokens are stored in the macOS keychain. They are added to requests by the app; a plugin never sees them.
- A plugin runs only after you approve it. Its files are fingerprinted, and any change suspends it.
- `wasm` plugins run in a sandbox, with limits on time, memory and the sites they can read.

## What it doesn't protect

- `exec` plugins run with your own permissions, without a sandbox. Only approve programs you trust.
- A token sent to an `http://` address travels unencrypted. Muro warns you before you approve the plugin.
