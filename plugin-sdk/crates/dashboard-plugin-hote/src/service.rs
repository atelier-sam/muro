//! La boucle de l'hôte : lire les lignes de l'application, lancer chaque rendu sur son fil, relayer ses lectures.
//!
//! Un fil lit (celui de l'appelant), un fil par rendu, un verrou autour de chaque ligne écrite. Un rendu vit dans
//! `rendus` tant qu'il tourne : c'est par là que les réponses HTTP et les annulations le rejoignent. Il s'en retire
//! AVANT d'écrire sa ligne `fin`, pour que l'application puisse relancer aussitôt sous le même numéro.

use std::collections::HashMap;
// `Read` en portée : sans lui, `take` se résout sur `R` (méthode du sur-trait de la borne) et déplace l'entrée, au
// lieu de `&mut R` (impl `Read for &mut R`, qui exige le trait importé).
use std::io::{self, BufRead, Read, Write};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use crate::bornes;
use crate::fuseau::Fuseau;
use crate::moteur::{Moteur, PAQUET};
use crate::protocole::{Entree, Sortie};
use crate::rendu::{self, Abandon, EchecHttp, FinRendu, Rendu, ReponseHttp, Reseau};

/// Le nom du moteur, annoncé dans la ligne `pret`.
pub const MOTEUR: &str = "wasmtime 51.0.0 (pulley64)";

/// L'intervalle auquel un rendu qui attend une lecture regarde s'il a été annulé.
const VEILLE: Duration = Duration::from_millis(50);

/// Écrit une ligne JSON à la fois, depuis n'importe quel fil.
struct Ecrivain<W: Write> {
    sortie: Mutex<W>,
}

impl<W: Write> Ecrivain<W> {
    /// Une ligne. Une écriture ratée veut dire que l'application est partie : il n'y a plus personne à qui le dire, le
    /// fil de lecture le verra à la fin de stdin.
    fn envoyer(&self, message: &Sortie) {
        let Ok(mut ligne) = serde_json::to_vec(message) else { return };
        ligne.push(b'\n');
        let mut sortie = self.sortie.lock().unwrap_or_else(PoisonError::into_inner);
        let _ = sortie.write_all(&ligne).and_then(|()| sortie.flush());
    }
}

/// Une lecture rendue par l'application : son numéro et ce que le plugin recevra.
type Livraison = (u32, Result<ReponseHttp, EchecHttp>);

/// Un rendu en cours, vu du fil de lecture.
struct EnCours {
    annulation: Arc<AtomicBool>,
    boite: Sender<Livraison>,
}

type Rendus = Arc<Mutex<HashMap<u64, EnCours>>>;

/// Le `Reseau` d'un rendu servi : chaque lecture part vers l'application et attend sa réponse.
struct Relais<W: Write> {
    id: u64,
    ecrivain: Arc<Ecrivain<W>>,
    boite: Receiver<Livraison>,
    annulation: Arc<AtomicBool>,
}

impl<W: Write + Send + 'static> Reseau for Relais<W> {
    fn http_get(
        &mut self,
        numero: u32,
        url: &str,
        entetes: &[String],
        echeance: Instant,
    ) -> Result<Result<ReponseHttp, EchecHttp>, Abandon> {
        self.ecrivain.envoyer(&Sortie::Http {
            id: self.id,
            lecture: numero,
            url: url.to_owned(),
            entetes: entetes.to_vec(),
        });
        let limite = Instant::now() + bornes::ATTENTE_LECTURE;
        loop {
            if self.annulation.load(Ordering::Relaxed) {
                return Err(Abandon::Annule);
            }
            let maintenant = Instant::now();
            if maintenant >= echeance {
                return Err(Abandon::EcheanceTotale);
            }
            if maintenant >= limite {
                return Ok(Err(EchecHttp::DelaiDepasse));
            }
            let attente = VEILLE.min(echeance - maintenant).min(limite - maintenant);
            match self.boite.recv_timeout(attente) {
                Ok((lecture, resultat)) if lecture == numero => return Ok(resultat),
                // Une réponse à une lecture abandonnée plus tôt (délai dépassé côté hôte) : elle n'a plus de lecteur.
                Ok(_) | Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => return Err(Abandon::ApplicationPartie),
            }
        }
    }

    fn journal(&mut self, ligne: &str) {
        self.ecrivain.envoyer(&Sortie::Journal { id: self.id, message: ligne.to_owned() });
    }
}

/// Une ligne lue, ou trop longue (déjà sautée jusqu'à sa fin).
enum Ligne {
    Lue(Vec<u8>),
    TropLongue,
}

/// Lit une ligne d'au plus `bornes::LIGNE_ENTREE` octets. `None` à la fin de l'entrée.
fn lire_ligne<R: BufRead>(entree: &mut R) -> io::Result<Option<Ligne>> {
    let mut ligne = Vec::new();
    let lus = entree.by_ref().take(bornes::LIGNE_ENTREE as u64 + 1).read_until(b'\n', &mut ligne)?;
    if lus == 0 {
        return Ok(None);
    }
    if ligne.last() == Some(&b'\n') {
        ligne.pop();
        return Ok(Some(Ligne::Lue(ligne)));
    }
    if ligne.len() <= bornes::LIGNE_ENTREE {
        // Dernière ligne sans retour à la ligne.
        return Ok(Some(Ligne::Lue(ligne)));
    }
    // Trop longue : sauter le reste, sans le garder.
    loop {
        let tampon = entree.fill_buf()?;
        if tampon.is_empty() {
            return Ok(Some(Ligne::TropLongue));
        }
        if let Some(position) = tampon.iter().position(|&o| o == b'\n') {
            entree.consume(position + 1);
            return Ok(Some(Ligne::TropLongue));
        }
        let n = tampon.len();
        entree.consume(n);
    }
}

/// Sert l'application jusqu'à `quitter` ou la fin de `entree`. Écrit d'abord la ligne `pret`.
///
/// À la sortie, tout rendu encore en cours est annulé (il s'arrête à sa prochaine tranche) ; ses lignes n'ont plus de
/// lecteur.
///
/// # Errors
/// Une erreur de lecture de `entree`.
pub fn servir<R, W>(mut entree: R, sortie: W, moteur: Arc<Moteur>) -> io::Result<()>
where
    R: BufRead,
    W: Write + Send + 'static,
{
    let ecrivain = Arc::new(Ecrivain { sortie: Mutex::new(sortie) });
    let rendus: Rendus = Arc::new(Mutex::new(HashMap::new()));
    ecrivain.envoyer(&Sortie::Pret { version: env!("CARGO_PKG_VERSION"), wit: PAQUET, moteur: MOTEUR });

    let resultat = (|| -> io::Result<()> {
        while let Some(ligne) = lire_ligne(&mut entree)? {
            let octets = match ligne {
                Ligne::Lue(octets) => octets,
                Ligne::TropLongue => {
                    ecrivain.envoyer(&Sortie::Protocole { detail: "ligne de plus de 2 Mo, ignorée".to_owned() });
                    continue;
                }
            };
            if octets.iter().all(u8::is_ascii_whitespace) {
                continue;
            }
            let message = match serde_json::from_slice::<Entree>(&octets) {
                Ok(m) => m,
                Err(e) => {
                    // Le motif de serde (ligne, colonne, champ attendu), jamais le contenu de la ligne.
                    let detail = rendu::borner(&format!("ligne illisible : {e}"), bornes::LIGNE_JOURNAL);
                    ecrivain.envoyer(&Sortie::Protocole { detail });
                    continue;
                }
            };
            match message {
                Entree::Quitter => return Ok(()),
                Entree::Annuler { id } => {
                    if let Some(en_cours) = rendus.lock().unwrap_or_else(PoisonError::into_inner).get(&id) {
                        en_cours.annulation.store(true, Ordering::Relaxed);
                    }
                }
                Entree::Http { id, lecture, resultat } => {
                    let livraison = match resultat.en_reponse() {
                        Ok(r) => r,
                        Err((detail, pour_le_plugin)) => {
                            ecrivain.envoyer(&Sortie::Protocole { detail });
                            Err(pour_le_plugin)
                        }
                    };
                    // Un rendu déjà fini (annulé, échu) n'a plus de boîte : la réponse tardive se perd, c'est voulu.
                    if let Some(en_cours) = rendus.lock().unwrap_or_else(PoisonError::into_inner).get(&id) {
                        let _ = en_cours.boite.send((lecture, livraison));
                    }
                }
                Entree::Rendre { id, module, sha256, config, fuseau } => {
                    lancer(&moteur, &ecrivain, &rendus, id, PathBuf::from(module), sha256, config, fuseau);
                }
            }
        }
        Ok(())
    })();

    // Plus personne n'écoute : chaque rendu s'arrête à sa prochaine tranche, ou dès que sa lecture voit la boîte fermée.
    for (_, en_cours) in rendus.lock().unwrap_or_else(PoisonError::into_inner).drain() {
        en_cours.annulation.store(true, Ordering::Relaxed);
    }
    resultat
}

/// Lance un rendu sur son fil, ou dit tout de suite pourquoi il ne part pas (`occupe`, `doublon`).
#[allow(clippy::too_many_arguments)]
fn lancer<W: Write + Send + 'static>(
    moteur: &Arc<Moteur>,
    ecrivain: &Arc<Ecrivain<W>>,
    rendus: &Rendus,
    id: u64,
    module: PathBuf,
    sha256: String,
    config: String,
    fuseau: Fuseau,
) {
    let refus = |echec: rendu::Echec| {
        let rendu = Rendu {
            fin: FinRendu::Echec(echec),
            calcul: Duration::ZERO,
            duree: Duration::ZERO,
            lectures: 0,
            journal: None,
        };
        ecrivain.envoyer(&Sortie::fin(id, rendu));
    };
    let (boite, reception) = mpsc::channel();
    let annulation = Arc::new(AtomicBool::new(false));
    {
        let mut en_cours = rendus.lock().unwrap_or_else(PoisonError::into_inner);
        if en_cours.contains_key(&id) {
            drop(en_cours);
            return refus(rendu::Echec::Doublon);
        }
        if en_cours.len() >= bornes::RENDUS_SIMULTANES {
            drop(en_cours);
            return refus(rendu::Echec::Occupe);
        }
        en_cours.insert(id, EnCours { annulation: Arc::clone(&annulation), boite });
    }

    let moteur = Arc::clone(moteur);
    let ecrivain_fil = Arc::clone(ecrivain);
    let rendus_fil = Arc::clone(rendus);
    let lance = thread::Builder::new().name(format!("rendu-{id}")).spawn(move || {
        let debut = Instant::now();
        let rendu = match moteur.charger(&module, &sha256) {
            Ok(charge) => {
                let relais = Relais {
                    id,
                    ecrivain: Arc::clone(&ecrivain_fil),
                    boite: reception,
                    annulation: Arc::clone(&annulation),
                };
                rendu::rendre(&moteur, &charge, &config, fuseau, Box::new(relais), annulation)
            }
            Err(echec) => Rendu {
                fin: FinRendu::Echec(echec),
                calcul: Duration::ZERO,
                duree: debut.elapsed(),
                lectures: 0,
                journal: None,
            },
        };
        rendus_fil.lock().unwrap_or_else(PoisonError::into_inner).remove(&id);
        ecrivain_fil.envoyer(&Sortie::fin(id, rendu));
    });
    if lance.is_err() {
        rendus.lock().unwrap_or_else(PoisonError::into_inner).remove(&id);
        refus(rendu::Echec::Instanciation("le fil du rendu n'a pas pu être créé".to_owned()));
    }
}

#[cfg(test)]
mod tests {
    use std::io::Cursor;

    use super::*;

    fn lignes(texte: &[u8]) -> Vec<Option<Vec<u8>>> {
        let mut entree = Cursor::new(texte.to_vec());
        let mut vues = Vec::new();
        while let Ok(Some(l)) = lire_ligne(&mut entree) {
            vues.push(match l {
                Ligne::Lue(o) => Some(o),
                Ligne::TropLongue => None,
            });
        }
        vues
    }

    #[test]
    fn les_lignes_se_lisent_une_a_une_meme_la_derniere_sans_retour() {
        assert_eq!(lignes(b"a\nbb\nccc"), [Some(b"a".to_vec()), Some(b"bb".to_vec()), Some(b"ccc".to_vec())]);
    }

    #[test]
    fn une_ligne_trop_longue_est_sautee_et_la_suivante_lue() {
        let mut texte = vec![b'x'; bornes::LIGNE_ENTREE + 10];
        texte.extend_from_slice(b"\nsuite\n");
        assert_eq!(lignes(&texte), [None, Some(b"suite".to_vec())]);
    }

    #[test]
    fn une_ligne_exactement_a_la_borne_passe() {
        let mut texte = vec![b'x'; bornes::LIGNE_ENTREE];
        texte.push(b'\n');
        let vues = lignes(&texte);
        assert_eq!(vues.len(), 1);
        assert!(vues.first().and_then(Option::as_ref).is_some_and(|l| l.len() == bornes::LIGNE_ENTREE));
    }
}
