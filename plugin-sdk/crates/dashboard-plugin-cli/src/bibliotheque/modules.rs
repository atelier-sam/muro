//! Les modules connus : quelle empreinte portait quelle version de quel plugin. C'est ce qui remplit `modules` dans un retrait, sans que
//! personne ne recopie une empreinte.
//!
//! Un registre, dans le dossier des accords, retient chaque module accepté ou signé d'ici, et n'en oublie aucun : l'index ne garde que la
//! dernière version, et l'accord d'une version relue deux fois ne garde que le second module.
//!
//! Seuls ce registre et les index signés comptent. La forge et son historique ne sont pas de confiance : une empreinte posée là ferait
//! arrêter un plugin sain, mille feraient refuser le retrait, et une fausse ferait croire que le bon module est connu.

use std::collections::BTreeSet;
use std::path::Path;

use dashboard_plugin::catalogue::Index;
use dashboard_plugin::manifeste::id_valide;
use dashboard_plugin::publication::{Retrait, VersionsRetirees, empreinte_valide};
use dashboard_plugin::semver::VersionSemVer;

use super::voulu::poser_durable;
use crate::erreur::{ErreurCli, Resultat};

/// Le registre, dans le dossier des accords : une ligne par module, `<id> <version> <sha256>`.
const REGISTRE: &str = "modules-connus";

/// Un module connu : le plugin, la version, l'empreinte.
type Connu = (String, String, String);

/// Ce qu'on sait des modules.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Modules(BTreeSet<Connu>);

impl Modules {
    /// Lit le registre. Absent : aucun module n'a encore été accepté ici.
    ///
    /// # Errors
    /// Il est abîmé : une ligne laissée de côté serait un module qu'un retrait n'arrête pas, sans le dire.
    pub fn lire(accords: &Path) -> Resultat<Self> {
        let f = accords.join(REGISTRE);
        let texte = match std::fs::read_to_string(&f) {
            Ok(t) => t,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Self::default()),
            Err(e) => return Err(ErreurCli::lecture(&f, &e)),
        };
        let ligne = |l: &str| match l.split(' ').collect::<Vec<_>>().as_slice() {
            [id, v, m] if id_valide(id) && VersionSemVer::lire(v).is_ok() && empreinte_valide(m) => {
                Some(((*id).to_owned(), (*v).to_owned(), (*m).to_owned()))
            }
            _ => None,
        };
        let lus: Option<BTreeSet<Connu>> = texte.lines().map(ligne).collect();
        lus.map(Self).ok_or_else(|| ErreurCli::appel(format!("Le registre des modules « {} » est abîmé.", f.display())))
    }

    /// Ajoute un module.
    pub fn ajouter(&mut self, id: &str, version: &str, sha256: &str) {
        self.0.insert((id.to_owned(), version.to_owned(), sha256.to_owned()));
    }

    /// Ajoute les modules que cet index propose.
    #[must_use]
    pub fn avec(mut self, index: &Index) -> Self {
        for f in &index.fiches {
            self.ajouter(&f.id, &f.version, &f.sha256);
        }
        self
    }

    /// Garde le registre, jusque sur le disque. Rien n'en sort jamais.
    ///
    /// # Errors
    /// Le disque ne répond pas.
    pub fn garder(&self, accords: &Path) -> Resultat<()> {
        if Self::lire(accords)? == *self {
            return Ok(());
        }
        let texte: String = self.0.iter().map(|(id, v, m)| format!("{id} {v} {m}\n")).collect();
        poser_durable(&accords.join(REGISTRE), texte.as_bytes())
    }

    /// Les empreintes d'une version ; `None` : de toutes.
    #[must_use]
    pub fn de(&self, id: &str, version: Option<&str>) -> Vec<String> {
        let siens = self.0.iter().filter(|(i, v, _)| i == id && version.is_none_or(|x| x == v));
        siens.map(|(_, _, m)| m).collect::<BTreeSet<_>>().into_iter().cloned().collect()
    }

    /// Ce module n'appartient qu'à des versions que ce retrait ne vise pas.
    fn d_une_autre_version(&self, r: &Retrait, module: &str) -> bool {
        let mut siens = self.0.iter().filter(|(_, _, m)| m == module).peekable();
        siens.peek().is_some() && siens.all(|(i, v, _)| !r.vise(i, v))
    }

    /// Ajoute à un retrait les empreintes connues des versions qu'il vise. Rend vrai s'il a changé.
    pub fn completer(&self, r: &mut Retrait) -> bool {
        let avant = r.clone();
        let par_version: Vec<Vec<String>> = match &r.versions {
            VersionsRetirees::Toutes => vec![self.de(&r.id, None)],
            VersionsRetirees::Liste(l) => l.iter().map(|v| self.de(&r.id, Some(v))).collect(),
        };
        // « Toutes » peut couvrir une version sans empreinte retirée avant : là, l'aveu reste.
        if r.versions != VersionsRetirees::Toutes && par_version.iter().all(|m| !m.is_empty()) {
            r.modules_inconnus = false;
        }
        joindre(&mut r.modules, par_version.into_iter().flatten());
        *r != avant
    }

    /// Les empreintes des retraits d'un index à composer. Le fichier des retraits dit quelles versions sont retirées ; les empreintes,
    /// elles, viennent de l'index d'avant et du registre. Un retrait inchangé garde les siennes ; celui dont on lève une version perd les
    /// modules connus pour être à elle, et garde ceux dont on ne sait rien.
    ///
    /// # Errors
    /// Un retrait n'arrêterait aucun module sans que personne ne l'ait choisi (1).
    pub fn remplir(&self, retraits: &mut [Retrait], precedent: &[Retrait]) -> Resultat<()> {
        for r in retraits {
            let siens: Vec<&Retrait> = precedent.iter().filter(|p| p.id == r.id && se_croisent(p, r)).collect();
            if let [p] = siens.as_slice()
                && p.versions == r.versions
            {
                (r.modules, r.modules_inconnus) = (p.modules.clone(), p.modules_inconnus);
                continue;
            }
            if !siens.is_empty() {
                let mut gardes = Vec::new();
                joindre(&mut gardes, siens.iter().flat_map(|p| p.modules.iter().cloned()));
                gardes.retain(|m| !self.d_une_autre_version(r, m));
                r.modules = gardes;
                r.modules_inconnus = siens.iter().any(|p| p.modules_inconnus);
            }
            self.completer(r);
            if r.modules.is_empty() && !r.modules_inconnus {
                return Err(ErreurCli::plugin(format!(
                    "Le retrait de {} n'arrêterait aucun module : aucune empreinte n'est connue pour les versions qui restent.",
                    r.id
                )));
            }
        }
        Ok(())
    }
}

/// Deux retraits du même plugin visent-ils une même version ?
fn se_croisent(a: &Retrait, b: &Retrait) -> bool {
    match (&a.versions, &b.versions) {
        (VersionsRetirees::Liste(a), VersionsRetirees::Liste(b)) => a.iter().any(|v| b.contains(v)),
        _ => true,
    }
}

/// Ajoute ce qui n'y est pas encore.
pub(super) fn joindre(ici: &mut Vec<String>, de_plus: impl IntoIterator<Item = String>) {
    for m in de_plus {
        if !ici.contains(&m) {
            ici.push(m);
        }
    }
}

/// Les empreintes que `connus` retire et que `ici` n'arrête plus, chacune avec son plugin : `<sha256> (<id>)`.
#[must_use]
pub fn absentes(connus: &[Retrait], ici: &[Retrait]) -> Vec<String> {
    let mut l = Vec::new();
    for r in connus {
        joindre(
            &mut l,
            r.modules.iter().filter(|m| !ici.iter().any(|a| a.arrete_module(m))).map(|m| format!("{m} ({})", r.id)),
        );
    }
    l
}

/// Une empreinte ne quitte un index que si on lève, en la nommant, une version du retrait qui la portait.
///
/// # Errors
/// Celles qui partiraient sans cela (1).
pub fn gardees(avant: &[Retrait], apres: &[Retrait], leves: &[String]) -> Resultat<()> {
    let leve = |r: &Retrait| super::voulu::versions(r).iter().any(|v| leves.contains(&format!("{}@{v}", r.id)));
    let perdues: Vec<&str> = avant
        .iter()
        .filter(|r| !leve(r))
        .flat_map(|r| r.modules.iter().map(move |m| (r, m)))
        .filter(|(_, m)| !apres.iter().any(|a| a.arrete_module(m)))
        .map(|(r, _)| r.id.as_str())
        .collect();
    match perdues.first() {
        None => Ok(()),
        Some(id) => Err(ErreurCli::plugin(format!(
            "Rien n'est signé : {} module(s) retiré(s) de {id} ne le seraient plus, sans retrait levé.",
            perdues.len()
        ))),
    }
}
