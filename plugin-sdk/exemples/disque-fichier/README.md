# Disk usage

A `file` plugin: Muro only reads `reponse.json`, and never runs the script that writes it.

1. Copy this folder to `~/Library/Application Support/Muro/plugins/disque`.
2. Run `./ecrire.sh` from that folder. It measures the disk and writes `reponse.json`.
3. Schedule `ecrire.sh` every 5 minutes, for example with `launchd`.

If the file stops being updated, the card says so after 15 minutes instead of showing an old value.
