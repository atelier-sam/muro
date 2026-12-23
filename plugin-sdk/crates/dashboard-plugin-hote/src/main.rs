//! `dashboard-plugin-hote` : l'hôte que l'application lance (`Contents/Helpers`) pour ses plugins `wasm`.
//!
//! Sans argument, il sert l'application sur stdin/stdout (`service::servir`) jusqu'à `{"op":"quitter"}` ou la fin de
//! stdin. `--version` imprime la version et le contrat. Rien d'autre : pas d'option qui desserre une borne.

use std::io::{self, BufReader};
use std::process::ExitCode;
use std::sync::Arc;

use dashboard_plugin_hote::Moteur;
use dashboard_plugin_hote::moteur::PAQUET;
use dashboard_plugin_hote::service::{self, MOTEUR};

fn main() -> ExitCode {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    match arguments.iter().map(String::as_str).collect::<Vec<_>>().as_slice() {
        [] => {}
        ["--version"] => {
            println!("dashboard-plugin-hote {} — {PAQUET} — {MOTEUR}", env!("CARGO_PKG_VERSION"));
            return ExitCode::SUCCESS;
        }
        _ => {
            eprintln!("usage : dashboard-plugin-hote [--version] (parle en JSON lines sur stdin/stdout)");
            return ExitCode::from(2);
        }
    }
    let moteur = match Moteur::nouveau() {
        Ok(m) => Arc::new(m),
        Err(e) => {
            eprintln!("dashboard-plugin-hote : le moteur ne démarre pas : {e}");
            return ExitCode::from(1);
        }
    };
    match service::servir(BufReader::new(io::stdin()), io::stdout(), moteur) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("dashboard-plugin-hote : lecture de stdin : {e}");
            ExitCode::from(1)
        }
    }
}
