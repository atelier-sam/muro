//! Le programme que le Dashboard lance : il lit la charge, écrit une réponse, rien d'autre.

use std::process::{Command, ExitCode};

use stat_rust::{lire_charge, reponse};

fn main() -> ExitCode {
    // Chemin absolu : le PATH que reçoit un plugin est réduit.
    let sortie = match Command::new("/usr/sbin/sysctl").args(["-n", "vm.loadavg"]).output() {
        Ok(o) if o.status.success() => String::from_utf8_lossy(&o.stdout).into_owned(),
        Ok(o) => {
            eprintln!("sysctl a quitté avec {}", o.status);
            return ExitCode::from(1);
        }
        Err(e) => {
            eprintln!("sysctl n'a pas pu être lancé : {e}");
            return ExitCode::from(1);
        }
    };
    let Some(charge) = lire_charge(&sortie) else {
        // Ce que dit stderr est ce que la personne lira dans le Dashboard quand le plugin échoue.
        eprintln!("charge illisible : « {} »", sortie.trim());
        return ExitCode::from(1);
    };
    let coeurs = std::thread::available_parallelism().map_or(1, std::num::NonZero::get);
    let maintenant = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| i64::try_from(d.as_secs()).unwrap_or(0));
    println!("{}", reponse(charge, coeurs, maintenant).en_json());
    ExitCode::SUCCESS
}
