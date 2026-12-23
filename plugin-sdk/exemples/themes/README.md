# Themes

A theme is a file, never code: colours for light and dark, and a choice of fonts.

Copy a `.theme.json` file to `~/Library/Application Support/Muro/themes/` and choose it in **Settings › Themes**. To write your own, start from `ardoise.theme.json` and check it:

```sh
dashboard-plugin theme verifier ardoise.theme.json
```

A theme whose text would be hard to read is refused, with the contrast it is missing.
