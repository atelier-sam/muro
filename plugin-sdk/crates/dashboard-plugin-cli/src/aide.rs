//! L'aide en anglais. Les commentaires de `cli.rs` donnent l'aide française (clap les lit) ; celle-ci la remplace, commande
//! par commande, quand la langue est l'anglais.

use clap::Command;

/// Une option : son nom dans `cli.rs`, son texte.
type Aides = [(&'static str, &'static str)];

const BOITE: &Aides = &[
    ("reglages", "A setting, KEY=VALUE (repeatable; wasm plugins)"),
    ("exemplaire", "The instance to render (wasm plugins)"),
    ("reponses", "Recorded responses served instead of the network (wasm plugins)"),
    ("horloge", "The time the plugin reads, in seconds since 1970 (wasm plugins)"),
    ("decalage", "A constant offset from UTC, in minutes (wasm plugins)"),
    ("fuseau", "A time zone, such as Europe/Paris (wasm plugins)"),
];

fn habiller(c: Command, texte: &'static str, options: &Aides) -> Command {
    options.iter().fold(c.about(texte), |c, (nom, aide)| c.mut_arg(*nom, |a| a.help(*aide)))
}

const PLUGIN: (&str, &str) = ("plugin", "The plugin's folder, or its plugin.json");

/// L'aide anglaise de l'outil.
#[must_use]
pub fn en_anglais(c: Command) -> Command {
    c.about("Muro plugins: create, check, run, preview and install them.")
        .mut_arg("lang", |a| a.help("Language of the messages; by default, the system's"))
        .mut_subcommand("init", |c| {
            habiller(
                c,
                "Create a plugin that works, with sample data",
                &[
                    ("dossier", "The plugin's folder (created if needed)"),
                    ("id", "Lowercase letters, digits and hyphens; by default, the folder's name"),
                    ("nom", "The name people see; by default, made from the id"),
                    ("composant", "What the plugin draws: stat, list, status, gauge or text"),
                    ("formes", "Sizes, preferred one first, separated by commas"),
                    ("modele", "python (a script), file (a file you keep up to date), shell or rust"),
                    ("transport", "Older templates: exec, fichier or wasm"),
                    ("pdk", "The folder of the dashboard-plugin-pdk crate (rust template); by default, Muro's public repository"),
                    ("forcer", "Overwrite existing files"),
                ],
            )
        })
        .mut_subcommand("validate", |c| {
            habiller(
                c,
                "Check the manifest, and an answer if you give one, with the app's own rules",
                &[
                    PLUGIN,
                    ("reponse", "An answer to check too (`-` for standard input)"),
                    ("maintenant", "The time to judge freshness at, in seconds since 1970"),
                ],
            )
        })
        .mut_subcommand("build", |c| {
            habiller(
                c,
                "Build a wasm plugin's module (needs Rust)",
                &[
                    PLUGIN,
                    ("hors_ligne", "Download nothing"),
                    ("verrouille", "Build like the library's robot: from scratch, with the exact versions of Cargo.lock [--locked]"),
                    ("rapport", "Also run the module once, without a network, and write the result to this JSON file"),
                ],
            )
        })
        .mut_subcommand("run", |c| {
            let c = habiller(
                c,
                "Run the plugin the way Muro does, and say what Muro would understand",
                &[PLUGIN, ("delai", "Time limit in seconds (10 in Muro)"), ("brut", "Print the raw answer too")],
            );
            habiller(c, "Run the plugin the way Muro does, and say what Muro would understand", BOITE)
        })
        .mut_subcommand("render", |c| {
            let c = habiller(c, "Draw the plugin's card with the installed app", BOITE);
            habiller(
                c,
                "Draw the plugin's card with the installed app",
                &[
                    PLUGIN,
                    ("reponse", "A saved answer; without it, the plugin is run"),
                    ("forme", "The size to draw; by default, the first in the manifest"),
                    ("theme", "light or dark"),
                    ("maintenant", "The time to judge freshness at, in seconds since 1970"),
                    ("sortie", "The PNG to write"),
                    ("hote", "The app's executable; by default, Muro in /Applications"),
                ],
            )
        })
        .mut_subcommand("install", |c| {
            habiller(
                c,
                "Check the plugin, then copy it to Muro's plugins folder. The person approves it in the app",
                &[PLUGIN, ("forcer", "Replace the version already installed")],
            )
        })
        .mut_subcommand("mcp", |c| c.about("MCP server on standard input and output, for AI agents"))
        .mut_subcommand("theme", |c| c.about("Wall themes: check a file (messages in French)"))
        .mut_subcommand("gabarit", |c| c.about("Music layouts: check a file (messages in French)"))
        .mut_subcommand("catalogue", |c| c.about("The public catalogue: check, index, sign (messages in French)"))
}
