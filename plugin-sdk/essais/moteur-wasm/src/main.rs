//! Banc jetable de la phase V2 § 2.0.
//!
//! ```text
//! essai-moteur-wasm composant <entree.wasm> <sortie.wasm>        enveloppe un module en composant
//! essai-moteur-wasm mesurer <cranelift|pulley> <composant.wasm> [rendus]
//! ```
//!
//! `mesurer` joue la configuration de l'hôte futur : mémoire 32 Mo par instance, échéance de calcul 2 s par époques,
//! une instance NEUVE par rendu. Il écrit une ligne JSON (temps de compilation, médiane et p95 d'un rendu, vitesse de
//! calcul pur). La mémoire maximale et la taille du binaire se lisent dehors (`/usr/bin/time -l`, `ls`).
#![allow(missing_docs)]

use std::time::{Duration, Instant};

use wasmtime::component::{Component, Linker};
use wasmtime::{Config, Engine, Result, Store, StoreContextMut, StoreLimits, StoreLimitsBuilder, bail, format_err};

/// 32 Mo de mémoire linéaire par instance (PLAN § 2.1).
const MEMOIRE_MAX: usize = 32 << 20;
/// Un tic d'époque toutes les 10 ms ; 200 tics = l'échéance de 2 s du PLAN.
const TIC: Duration = Duration::from_millis(10);
const ECHEANCE_TICS: u64 = 200;

struct Etat {
    limites: StoreLimits,
}

fn main() -> Result<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.iter().map(String::as_str).collect::<Vec<_>>().as_slice() {
        ["composant", entree, sortie] => composant(entree, sortie),
        ["mesurer", mode, wasm] => mesurer(mode, wasm, 200),
        ["mesurer", mode, wasm, n] => mesurer(mode, wasm, n.parse()?),
        _ => bail!("usage : composant <entree> <sortie> | mesurer <cranelift|pulley> <composant> [rendus]"),
    }
}

/// Enveloppe un module `wasm32-unknown-unknown` (qui porte sa description d'interface) en composant.
fn composant(entree: &str, sortie: &str) -> Result<()> {
    let module = std::fs::read(entree)?;
    let octets = wit_component::ComponentEncoder::default()
        .module(&module)
        .map_err(|e| format_err!("{e}"))?
        .validate(true)
        .encode()
        .map_err(|e| format_err!("{e}"))?;
    std::fs::write(sortie, octets)?;
    Ok(())
}

fn moteur(mode: &str) -> Result<Engine> {
    let mut config = Config::new();
    config.epoch_interruption(true);
    match mode {
        "cranelift" => {}
        #[cfg(feature = "pulley")]
        "pulley" => {
            config.target("pulley64")?;
        }
        autre => bail!("mode inconnu ou non compilé : {autre}"),
    }
    Engine::new(&config)
}

/// Les données d'un rendu type : 300 entités d'environ 70 octets (autour de 25 Ko), le volume d'un `GET /api/states`
/// de quelques dizaines d'entités ou d'un flux de titres.
fn config_type(boucle: u64) -> String {
    let donnees: Vec<String> = (0..300)
        .map(|i| format!("{{\"nom\":\"capteur.piece_{i:03}_temperature\",\"valeur\":{}.{}}}", 10 + i % 17, i % 10))
        .collect();
    format!("{{\"boucle\":{boucle},\"donnees\":[{}]}}", donnees.join(","))
}

fn rendre(moteur: &Engine, composant: &Component, config: &str, tics: u64) -> Result<(String, Duration)> {
    let mut linker: Linker<Etat> = Linker::new(moteur);
    linker.root().func_wrap("journal", |_: StoreContextMut<'_, Etat>, (_msg,): (String,)| Ok(()))?;
    let debut = Instant::now();
    let mut store = Store::new(moteur, Etat { limites: StoreLimitsBuilder::new().memory_size(MEMOIRE_MAX).build() });
    store.limiter(|e| &mut e.limites);
    store.set_epoch_deadline(tics);
    let instance = linker.instantiate(&mut store, composant)?;
    let fonction = instance.get_typed_func::<(String,), (Result<String, String>,)>(&mut store, "rendre")?;
    let (reponse,) = fonction.call(&mut store, (config.to_string(),))?;
    let duree = debut.elapsed();
    Ok((reponse.map_err(|e| format_err!("le plugin refuse : {e}"))?, duree))
}

fn mesurer(mode: &str, wasm: &str, rendus: usize) -> Result<()> {
    let moteur = moteur(mode)?;
    // L'horloge des époques : un fil qui compte 10 ms ; l'hôte futur fera de même.
    let tic = moteur.clone();
    std::thread::spawn(move || {
        loop {
            std::thread::sleep(TIC);
            tic.increment_epoch();
        }
    });
    let octets = std::fs::read(wasm)?;
    let debut = Instant::now();
    let composant = Component::new(&moteur, &octets)?;
    let compilation = debut.elapsed();

    let config = config_type(0);
    let mut durees = Vec::with_capacity(rendus);
    let mut sortie_octets = 0;
    for _ in 0..rendus {
        let (sortie, duree) = rendre(&moteur, &composant, &config, ECHEANCE_TICS)?;
        sortie_octets = sortie.len();
        durees.push(duree);
    }
    durees.sort();
    let mediane = durees.get(durees.len() / 2).copied().unwrap_or_default();
    let p95 = durees.get(durees.len() * 95 / 100).copied().unwrap_or_default();

    // Calcul pur : 5 millions d'itérations d'un congruentiel, échéance relevée à 60 s pour la MESURER sans la subir.
    let (_, calcul) = rendre(&moteur, &composant, &config_type(5_000_000), 6_000)?;

    // Contrôle positif de l'échéance : une boucle sans fin doit être tuée vers 2 s, pas laisser le rendu courir.
    let debut = Instant::now();
    let tue = rendre(&moteur, &composant, &config_type(u64::MAX), ECHEANCE_TICS).is_err();
    let echeance = debut.elapsed();

    println!(
        "{{\"mode\":\"{mode}\",\"compilation_ms\":{:.1},\"rendus\":{rendus},\"rendu_mediane_us\":{},\"rendu_p95_us\":{},\
         \"sortie_octets\":{sortie_octets},\"calcul_5m_ms\":{:.1},\"boucle_sans_fin_tuee\":{tue},\"tuee_apres_ms\":{:.0}}}",
        compilation.as_secs_f64() * 1000.0,
        mediane.as_micros(),
        p95.as_micros(),
        calcul.as_secs_f64() * 1000.0,
        echeance.as_secs_f64() * 1000.0,
    );
    Ok(())
}
