# Mac load

An `exec` plugin written in Rust. It prints the Mac's load every 30 seconds, as a `stat`.

```sh
./installer.sh ~/Library/Application\ Support/Muro/plugins/charge
```

The script builds the program and copies it with its manifest. Like any `exec` plugin, it runs with your own permissions, without a sandbox.
