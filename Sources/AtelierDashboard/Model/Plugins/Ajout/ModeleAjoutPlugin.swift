import Foundation
import Observation
import MonitorEngine

// MARK: - Ajouter un plugin sans aide : le parcours, vivant
//
// `ParcoursAjout` dit quelle étape suit ; ce modèle fait le travail avec ce qui existe déjà : la bibliothèque pose le module
// (`ModeleCatalogue.agir`), le registre note l'accord (`ModelePlugins.approuver`), le mur écrit sa place (`accueillir`). Aucune règle de
// ces trois-là n'est refaite ici.
//
// CE QUI N'EST PAS ÉCRIT AVANT « TERMINER »
//  - le mur : le plugin accepté lui est tenu caché (`tenirHorsDuMur`), sinon il s'écrirait tout seul dans `mur.json` ;
//  - la clé et les réglages : ils vivent dans `brouillon`, en mémoire. L'essai lit avec eux sans passer par le trousseau
//    (`JetonsPlugin.pourUnEssai`). « Terminer » les range, et seulement s'ils ont été essayés avec succès ou gardés exprès.
//
// « Terminer » qui échoue au dernier moment (mur, disque) reprend ce qu'il vient d'écrire : la clé d'avant revient, la neuve s'efface.
//
// QUITTER défait ce que le parcours a fait : la saisie est oubliée tout de suite, une connexion ouverte ici est refermée, et l'accord donné
// ici est retiré, pour qu'un plugin à moitié ajouté ne tourne pas dans un coin. Le module reste dans le dossier, arrêté. L'accord d'une MISE À JOUR
// reste : le plugin tournait déjà, l'arrêter parce qu'on ferme une page serait une punition. L'app quittée au milieu fait pareil au lancement
// suivant, par la note écrite avant l'accord (`NoteAjout`).
//
// ⚠ Rien de la saisie n'entre dans un message, un journal ni une erreur : les phrases viennent d'`EssaiConnexion`.

@MainActor
@Observable
final class ModeleAjoutPlugin {

    typealias Provenance = ProvenancePlugin

    /// « J'accepte une version plus ancienne » vaut pour CE plugin et CE contenu : l'un des deux change, la case se décoche.
    struct DescenteAcceptee: Equatable, Sendable {
        let plugin: String
        let empreinte: EmpreintePlugin
    }

    /// Le plugin dont la fiche est ouverte, FIGÉ : c'est ce que la personne lit, donc ce qu'elle accepte.
    struct Sujet: Equatable {
        let id: String
        let nom: String
        let description: String?
        let provenance: Provenance
        let manifeste: ManifestePlugin
        /// À installer ou à mettre à jour ; `nil` : le plugin est déjà dans le dossier, tel qu'on le montre.
        let fiche: FicheCatalogue?
        /// Pour un plugin du dossier : l'empreinte de ce qui est montré.
        let vue: EmpreintePlugin?
        /// La réponse d'exemple de l'auteur, ou la dernière vraie : de quoi dessiner la carte.
        let exemple: ReponsePlugin?
        let accord: AccordRegroupe
        /// Tout ce que montrait la fiche d'avant (« Le détail technique »).
        let detail: PlanApprobationPlugin
        /// Ce qui a changé de main, et ce qui s'ajoute, depuis un accord d'avant (rouge).
        let alertes: [String]
        let ajouts: [String]
        /// Déjà accepté tel quel : il n'y a qu'à le connecter ou à le placer.
        let dejaAccepte: Bool
        let dejaAuMur: Bool
        /// Le droit de passer devant le mur en cas de panne, tel qu'il est aujourd'hui.
        let alerteEchec: Bool

        /// L'accord demandé descend-il de version ? La case à cocher, pour ce contenu précis.
        var descente: DescenteAcceptee? {
            guard detail.descente != nil, let vue else { return nil }
            return DescenteAcceptee(plugin: id, empreinte: vue)
        }
    }

    enum Travail: Equatable { case installation, essai }

    private(set) var parcours: ParcoursAjout?
    private(set) var sujet: Sujet?
    /// Ce qui empêche d'avancer, en une phrase. Remis à `nil` par le geste suivant.
    private(set) var message: String?
    private(set) var travail: Travail?
    private(set) var brouillon: BrouillonExemplaire?
    private(set) var issue: IssueEssai?
    private(set) var place: PlaceProposee?

    @ObservationIgnored let catalogue: ModeleCatalogue
    @ObservationIgnored let plugins: ModelePlugins
    @ObservationIgnored let mur: ModeleDispositionMur
    /// Rend une unité retirée (`SettingsStore.ajouterUnite`) : sans « Maison », un plugin de lampes quitterait le mur aussitôt posé.
    @ObservationIgnored private let ajouterUnite: (String) -> Void

    /// Les paroles se cherchent-elles sur Internet ? Une source de musique y enverrait le titre et l'artiste.
    @ObservationIgnored var parolesPermises: () -> Bool = { SettingsStore.parolesPermises() }

    /// Avance à chaque parcours ouvert ou quitté : ce qui revient d'une attente vérifie qu'il est encore chez lui.
    @ObservationIgnored private var numero = 0
    /// Avance à chaque demande d'ouvrir ou de quitter : la dernière gagne.
    @ObservationIgnored private var demandes = 0
    /// Ce qui se défait, ou s'installe encore, pour chaque plugin quitté. Le même plugin ne se rouvre qu'après : un défaire en retard
    /// retirerait l'accord du nouveau parcours.
    @ObservationIgnored private var fermetures: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var accords: [String: Task<Void, Never>] = [:]
    /// Avance à chaque frappe : l'essai d'une saisie d'avant ne vaut rien pour celle d'après.
    @ObservationIgnored private var saisie = 0
    @ObservationIgnored private var tacheEssai: Task<Void, Never>?
    @ObservationIgnored private var suivi = Suivi()

    /// Ce que ce parcours a fait, pour pouvoir le défaire.
    private struct Suivi {
        var accordDonneIci = false
        /// Un plugin accepté mais coupé, que le parcours a rallumé.
        var rallumeIci = false
        var exemplaire = ExemplairePlugin.principal
        var exemplaireExistait = false
        /// Ce que le disque sait de ce parcours. Ses connexions sont celles à refermer : jamais une que le parcours n'a pas ouverte.
        var note: NoteAjout?
        var gardeQuandMeme = false
    }

    init(catalogue: ModeleCatalogue, plugins: ModelePlugins, mur: ModeleDispositionMur, ajouterUnite: @escaping (String) -> Void) {
        self.catalogue = catalogue; self.plugins = plugins; self.mur = mur; self.ajouterUnite = ajouterUnite
    }

    var etape: ParcoursAjout.Etape? { parcours?.etape }

    /// Une saisie ou un placement est en cours : rien de ce qui vient du dehors ne doit l'interrompre.
    var occupe: Bool {
        switch etape {
        case .connecter?, .placer?: true
        default: travail == .installation
        }
    }

    /// La bibliothèque a retiré ce plugin depuis que le parcours est ouvert.
    var retire: Bool {
        guard occupe, let id = sujet?.id, case .retire? = plugins.entree(id)?.approbation else { return false }
        return true
    }
    static var phraseRetire: String { L("Ce plugin n'est plus accepté par la bibliothèque.") }

    /// Ce que la fiche montre est-il déjà accepté, maintenant ?
    var accordDejaDonne: Bool {
        guard let s = sujet, let e = plugins.entree(s.id), e.approbation == .approuve else { return false }
        return s.fiche.map(estPose) ?? (e.empreinte == s.vue)
    }

    /// Le bouton dit ce qu'il fait : un accord ne se donne pas sous « Continuer ».
    var titreDuGeste: String { accordDejaDonne ? L("Continuer") : L("Accepter et continuer") }

    /// Le droit de passer devant le mur : celui en vigueur, sinon celui que la fiche a lu.
    var alerteEchecActuelle: Bool {
        guard let s = sujet else { return false }
        return accordDejaDonne ? plugins.entree(s.id)?.alerteEchec ?? s.alerteEchec : s.alerteEchec
    }

    func reglerAlerteEchec(_ permise: Bool) async {
        guard accordDejaDonne, let id = sujet?.id else { return }
        await plugins.regler(id, alerteEchec: permise)
    }

    /// Ce que VoiceOver annonce quand l'essai avance.
    var annonce: String? {
        if retire { return Self.phraseRetire }
        if travail == .essai { return L("Je demande à ta maison…") }
        if let t = issue?.trouvaille { return ([t.titre] + t.details).joined(separator: ", ") }
        return issue?.phrase ?? message
    }

    /// La réponse à dessiner : celle du vrai serveur dès qu'elle est là, l'exemple avant.
    var reponseMontree: ReponsePlugin? { issue?.trouvaille?.reponse ?? sujet?.exemple }

    // MARK: Ouvrir

    /// Ouvre la fiche d'un plugin de la bibliothèque ou du dossier. `false` : on ne le connaît pas. Rien n'est téléchargé ni accepté.
    /// Une demande plus récente arrivée pendant l'attente l'emporte : celle-ci s'efface, et rend `true`.
    @discardableResult
    func ouvrir(_ id: String) async -> Bool {
        demandes += 1
        let demande = demandes
        await fermer(pour: id)
        await fermetures[id]?.value
        await accords[id]?.value
        guard demande == demandes else { return true }
        let s = await composer(id)
        guard demande == demandes else { return true }
        guard let s else { return false }
        numero += 1
        catalogue.ajout = self
        sujet = s
        parcours = ParcoursAjout(plugin: id)
        return true
    }

    /// Un lien `muro://plugin/<id>` a demandé un plugin (`ModeleCatalogue.preparation`) : sa fiche s'ouvre, et s'arrête là. N'importe
    /// quel site peut envoyer un lien : il n'interrompt jamais une saisie ni un placement en cours (la bibliothèque le garde).
    @discardableResult
    func suivreLeLien() async -> Bool {
        guard let id = catalogue.preparation?.id, travail == nil, !occupe, sujet?.id != id || parcours?.enCours != true else { return false }
        return await ouvrir(id) && sujet?.id == id
    }

    private func composer(_ id: String) async -> Sujet? {
        let entree = plugins.entree(id)
        let plan = catalogue.plan.fiche(id)
        let fiche: FicheCatalogue? = plan?.bouton == nil ? nil : catalogue.ficheLue(id)
        guard let m = fiche?.manifeste ?? entree?.manifeste else { return nil }
        let montree: EntreePlugin
        if let fiche {
            // Comme si le module était déjà là : la même fiche technique, avec l'empreinte que l'index annonce.
            let dossier = plugins.dossier.appending(path: id, directoryHint: .isDirectory)
            let module = if case .wasm(let nom, _) = m.transport { dossier.appending(path: nom).path } else { dossier.path }
            montree = EntreePlugin(decouvert: PluginDecouvert(id: id, dossier: dossier, lecture: .valide(m, octets: Data())), approbation: .nonApprouve,
                                   empreinte: EmpreintePlugin(manifeste: "", fichiers: [module: fiche.sha256]),
                                   origine: OrigineCatalogue(version: fiche.version, sha256: fiche.sha256, source: fiche.source, auteur: fiche.auteur,
                                                             commit: fiche.commit, nom: fiche.nom))
        } else if let entree {
            montree = entree
        } else { return nil }
        let detail = PlanApprobationPlugin.calculer(montree)
        let provenance: Provenance, publiee = catalogue.ficheLue(id)
        if let fiche {
            provenance = .signee(version: fiche.version, auteur: fiche.auteur, source: fiche.source)
        } else {
            // Jugée à l'instant, pas à la dernière découverte.
            let provenances = plugins.provenances
            provenance = await Task.detached(priority: .userInitiated) { provenances.de(montree) }.value
        }
        // Les mots et l'exemple de l'index ne parlent que du plugin qu'il a signé, pas d'un autre qui porte son nom.
        let signee = provenance.verifie ? publiee : nil
        return Sujet(id: id, nom: detail.nom, description: signee.map { PlanCatalogue.assainir($0.description.enService) },
                     provenance: provenance, manifeste: m, fiche: fiche, vue: fiche == nil ? entree?.empreinte : nil,
                     exemple: entree?.lecture.reponse ?? signee?.exemple, accord: .calculer(m, parolesPermises: parolesPermises()), detail: detail,
                     alertes: fiche == nil ? detail.alertes : plan?.alertes ?? [], ajouts: fiche == nil ? detail.ajouts : plan?.ajouts ?? [],
                     dejaAccepte: fiche == nil && entree?.approbation == .approuve,
                     // Un plugin mis à jour quitte le mur le temps d'être relu : sa place l'attend, elle n'est pas à refaire.
                     dejaAuMur: plugins.accord(id)?.decision == .approuve && plugins.entrees(de: id).contains { mur.aSaPlace($0.ref) },
                     alerteEchec: plugins.accord(id)?.alerteEchec ?? false)
    }

    // MARK: Accepter

    func lireLAccord() {
        message = nil
        parcours?.faire(.lireLAccord)
    }

    /// La personne accepte CE QU'ELLE LIT (`sujet`) : le module est posé s'il ne l'est pas, puis l'accord est noté, s'il porte bien sur le
    /// même manifeste et le même module. Au moindre écart, rien n'est accepté et la fiche se relit.
    ///
    /// `alerteEchec` nil : le droit de passer devant le mur reste ce qu'il est.
    func accepter(alerteEchec: Bool? = nil, descente: DescenteAcceptee? = nil) async {
        guard travail == nil, etape == .accord, let s = sujet else { return }
        message = nil
        let avant = plugins.entree(s.id)?.approbation ?? .nonApprouve
        if case .retire(let arret) = avant, s.fiche == nil { message = arret.phrase; return }
        // La note d'abord : l'app quittée entre l'accord et « Terminer » laisserait un plugin accepté que personne n'a fini d'ajouter.
        if suivi.note == nil {
            let accord: NoteAjout.Accord = switch avant {
            case .nonApprouve, .refuse: .neuf
            case .desactive: .rallume
            case .approuve, .suspendu, .retire: .garde
            }
            let note = NoteAjout(plugin: s.id, accord: accord)
            guard plugins.noterAjout(note) else { message = Self.phraseSansNote; return }
            suivi.note = note
        }
        // Un plugin déjà au mur y reste ; les autres en sont tenus à l'écart AVANT que l'accord les rende posables.
        if !s.dejaAuMur { plugins.tenirHorsDuMur(s.id) }
        travail = .installation
        // Le droit EN VIGUEUR, pas celui que la fiche avait lu : revenu en arrière, il a pu être donné entre-temps.
        let n = numero, droit = alerteEchec ?? alerteEchecActuelle, fait = suivi
        let t = Task { await accorderPuisContinuer(s, avant: avant, deja: fait, numero: n, alerteEchec: droit, descente: descente) }
        accords[s.id] = t
        await t.value
        if accords[s.id] == t { accords[s.id] = nil }
    }

    static var phraseSansNote: String {
        L("Cet ajout n'a pas pu être noté sur le disque : rien n'est accepté. Libère de la place, puis réessaie.")
    }

    private func accorderPuisContinuer(_ s: Sujet, avant: EtatApprobation, deja: Suivi, numero n: Int, alerteEchec: Bool,
                                       descente: DescenteAcceptee?) async {
        let refus = await accorder(s, alerteEchec: alerteEchec, accepterDescente: descente != nil && descente == s.descente)
        // Au second « Continuer », l'accord est déjà là : c'est encore CE parcours qui l'a donné, et quitter le reprend.
        let neuf = deja.accordDonneIci || [.nonApprouve, .refuse].contains(avant) && plugins.entree(s.id)?.approbation == .approuve
        let rallume = deja.rallumeIci || avant == .desactive
        // Ce qui a changé se relit : la fiche montre ce qui est vrai maintenant, et attend un autre oui.
        let neuve = refus == nil ? nil : await composer(s.id)
        guard n == numero else {
            // Quitté pendant l'installation : l'accord qui vient d'être noté ne vaut plus. `travail` est à qui a pris la suite.
            await retirerLAccord(s.id, neuf: neuf, rallume: rallume)
            plugins.rendreAuMur(s.id)
            return
        }
        travail = nil
        if neuf { suivi.accordDonneIci = true }
        if rallume { suivi.rallumeIci = true }
        if let refus {
            message = refus
            if let neuve { sujet = neuve }
            return
        }
        await preparerLaConnexion(s.id)
    }

    /// Défait l'accord donné ici, puis efface la note ; elle reste tant que le registre n'a pas suivi, pour le lancement suivant.
    private func retirerLAccord(_ id: String, neuf: Bool, rallume: Bool) async {
        if neuf { await plugins.oublier(id) } else if rallume { await plugins.regler(id, actif: false) }
        if neuf || rallume, plugins.entree(id)?.approbation == .approuve { return }
        plugins.effacerLaNote(id)
    }

    /// `nil` : l'accord est noté.
    private func accorder(_ s: Sujet, alerteEchec: Bool, accepterDescente: Bool) async -> String? {
        let change = L("« \(s.nom) » a changé pendant que tu le lisais : rien n'est accepté, relis-le.")
        let vue: EmpreintePlugin
        if let fiche = s.fiche {
            // Déjà posé par ce parcours (un retour en arrière) : rien à refaire.
            if !estPose(fiche) {
                guard catalogue.ficheLue(s.id) == fiche else { return change }
                _ = await catalogue.agir(s.id)
                guard estPose(fiche) else {
                    if let m = catalogue.messages[s.id], !m.reussi { return m.phrase }
                    return change
                }
            }
            guard let posee = plugins.entree(s.id)?.empreinte else { return change }
            vue = posee
        } else {
            guard let v = s.vue else { return s.detail.problemes.first ?? change }
            vue = v
        }
        let entree = plugins.entree(s.id)
        // Accepté à l'instant par la confirmation simple d'une mise à jour, ou avant ce parcours.
        let droitAChanger = plugins.accord(s.id).map { $0.alerteEchec != alerteEchec } ?? false
        if entree?.approbation == .approuve, entree?.empreinte == vue {
            if droitAChanger { await plugins.regler(s.id, alerteEchec: alerteEchec) }
            return nil
        }
        if entree?.approbation == .desactive, entree?.empreinte == vue {
            if droitAChanger { await plugins.regler(s.id, alerteEchec: alerteEchec) }
            await plugins.regler(s.id, actif: true)
            return plugins.entree(s.id)?.approbation == .approuve ? nil : plugins.avertissement ?? change
        }
        let ok = await plugins.approuver(s.id, vue: vue, alerteEchec: alerteEchec, accepterDescente: accepterDescente)
        return ok ? nil : plugins.avertissement ?? change
    }

    /// Ce qui est dans le dossier est-il exactement ce que la fiche montrait ?
    private func estPose(_ fiche: FicheCatalogue) -> Bool {
        guard let e = plugins.entree(fiche.id) else { return false }
        return e.manifeste == fiche.manifeste && e.empreinte?.fichiers.values.contains(fiche.sha256) == true
            && e.provenance.publication.map { $0.auteur == fiche.auteur && $0.source == fiche.source } == true
    }

    /// L'exemplaire à régler : le premier qui en a besoin, sinon le premier. L'étape « Connecter » n'existe que pour un plugin qui a un réglage
    /// requis ou un jeton, et pas pour un exemplaire que la personne a déjà réglé.
    private func preparerLaConnexion(_ id: String) async {
        let entrees = plugins.entrees(de: id)
        guard let e = entrees.first(where: { !$0.etatExemplaire.estPret }) ?? entrees.first, let m = e.manifeste else { return }
        // Un retour en arrière puis « Continuer » : la saisie est encore là.
        if brouillon == nil {
            suivi.exemplaire = e.exemplaire.id
            suivi.exemplaireExistait = plugins.exemplaires.de(plugin: id).contains { $0.id == e.exemplaire.id }
            // Tout ce qui pourra être à défaire, avant que rien ne s'ouvre ni ne s'écrive.
            let poses = plugins.jetonsPoses(plugin: id, id: e.exemplaire.id), neufs = m.secrets.filter { !poses.contains($0.nom) }
            let note = NoteAjout(plugin: id, accord: suivi.note?.accord ?? .garde, exemplaire: e.exemplaire.id,
                                 exemplaireNeuf: !suivi.exemplaireExistait, connexions: neufs.filter { $0.oauth2 != nil }.map(\.nom),
                                 jetons: neufs.filter { $0.oauth2 == nil }.map(\.nom))
            guard plugins.noterAjout(note) else {
                // La première note est encore là : quitté maintenant, l'accord se défera quand même.
                let fait = suivi
                suivi = Suivi()
                message = Self.phraseSansNote
                await retirerLAccord(id, neuf: fait.accordDonneIci, rallume: fait.rallumeIci)
                return
            }
            suivi.note = note
            // `modifie` non nul : une connexion OAuth peut se faire tout de suite, l'exemplaire a déjà sa place au trousseau.
            var b = BrouillonExemplaire(retouche: e.exemplaire, sites: plugins.sitesDesJetons(plugin: id, id: e.exemplaire.id))
            b.nom = e.exemplaire.nomAffiche
            brouillon = b
        }
        let demande = m.reglages.contains(where: \.requis) || !m.secrets.isEmpty
        let aConnecter = !e.etatExemplaire.estPret || (demande && !suivi.exemplaireExistait)
        parcours?.faire(.accorde(aConnecter: aConnecter))
        if etape == .placer { proposerLaPlace() }
    }

    // MARK: Connecter

    var champs: [ChampFormulaire] {
        guard let m = sujet?.manifeste, let brouillon else { return [] }
        return PlanFormulaireExemplaire.champs(manifeste: m, brouillon: brouillon)
    }

    var champsJetons: [ChampJeton] {
        guard let s = sujet, let brouillon else { return [] }
        let e = ExemplairePlugin(plugin: s.id, id: suivi.exemplaire)
        // `entrees` est lu pour que l'écran suive une connexion qui aboutit.
        let poses = plugins.entrees.first { $0.id == e.cle }?.jetonsPoses ?? []
        return PlanFormulaireExemplaire.champsJetons(manifeste: s.manifeste, brouillon: brouillon, poses: poses,
                                                     connexions: plugins.connexionsExemplaires.etats(de: e))
    }

    /// Un champ change : `cle` est celle de `ChampFormulaire` ou de `ChampJeton`. L'essai d'avant ne vaut plus.
    func saisir(_ cle: String, _ valeur: String) {
        guard etape == .connecter, brouillon?.saisies[cle] != valeur else { return }
        brouillon?.saisies[cle] = valeur
        brouillon?.refus.removeAll { $0.cle == cle }
        oublierLEssai()
    }

    private func oublierLEssai() {
        saisie += 1
        tacheEssai?.cancel()
        tacheEssai = nil
        if travail == .essai { travail = nil }
        issue = nil
        suivi.gardeQuandMeme = false
        message = nil
    }

    func seConnecter(_ nom: String) {
        guard etape == .connecter, let id = sujet?.id else { return }
        oublierLEssai()
        plugins.connecter(plugin: id, id: suivi.exemplaire, nom: nom)
    }

    func annulerLaConnexion(_ nom: String) {
        guard let id = sujet?.id else { return }
        plugins.annulerConnexion(plugin: id, id: suivi.exemplaire, nom: nom)
    }

    /// Demande au vrai serveur, avec ce qui est tapé. Une saisie incomplète se dit champ par champ, et rien ne part.
    func essayer() async {
        guard etape == .connecter, travail == nil, !retire, let s = sujet, let saisies = brouillon?.saisies else { return }
        oublierLEssai()
        let connectes = plugins.jetonsPoses(plugin: s.id, id: suivi.exemplaire)
        if let manque = s.manifeste.secretsDeLecture.first(where: { $0.oauth2 != nil && !connectes.contains($0.nom) }), let o = manque.oauth2 {
            message = L("Connecte-toi d'abord chez « \(PlanApprobationPlugin.site(o.autorisation)) ».")
            return
        }
        let n = numero, frappe = saisie, exemplaire = suivi.exemplaire
        travail = .essai
        let t = Task {
            let r = await plugins.essayer(plugin: s.id, id: exemplaire, saisies: saisies)
            guard n == numero, frappe == saisie else { return }
            travail = nil
            switch r {
            case .failure(let e): refuser(e.refus)
            case .success(let lu):
                brouillon?.refus = []
                issue = JugementEssai.juger(lu.resultat, constats: lu.constats, manifeste: s.manifeste)
            }
        }
        tacheEssai = t
        await t.value
    }

    private func refuser(_ refus: [RefusSaisie]) {
        brouillon?.refus = refus
        message = refus.first { $0.cle == nil }?.phrase
    }

    /// L'essai a réussi : on peut passer au mur.
    var peutPlacer: Bool { etape == .connecter && travail == nil && !retire && issue?.trouvaille != nil }
    /// L'essai a échoué, mais la saisie est complète : la personne peut la garder quand même (un serveur éteint ce soir).
    var peutGarderQuandMeme: Bool { etape == .connecter && travail == nil && !retire && issue != nil && issue?.trouvaille == nil }

    func placerSurLeMur() {
        guard peutPlacer else { return }
        versLaPlace()
    }

    func garderQuandMeme() {
        guard peutGarderQuandMeme else { return }
        suivi.gardeQuandMeme = true
        versLaPlace()
    }

    private func versLaPlace() {
        message = nil
        if parcours?.faire(.connexionReglee) == true { proposerLaPlace() }
    }

    // MARK: Placer

    private var ref: WidgetRef? { sujet.map { .plugin($0.id, exemplaire: suivi.exemplaire) } }
    private var entree: EntreePlugin? { sujet.flatMap { s in plugins.entrees.first { $0.pluginId == s.id && $0.exemplaire.id == suivi.exemplaire } } }

    private func proposerLaPlace() {
        guard let ref, let e = entree else { return }
        // Le mur d'à présent, même réécrit dehors il y a une seconde.
        mur.recharger()
        var p = mur.proposer(ref, formes: e.formes, plafond: e.plafond)
        p.dejaAuMur = sujet?.dejaAuMur == true && mur.aSaPlace(ref)
        place = p
    }

    /// « Terminer » : la clé et les réglages, puis la place, une seule fois.
    func terminer() { finir(.montrer) }
    /// « Le ranger sans l'afficher » : tout est réglé, rien ne paraît sur le mur.
    func ranger() { finir(.ranger) }

    private func finir(_ accueil: ModeleDispositionMur.Accueil) {
        guard etape == .placer, travail == nil, let s = sujet, let ref, let e = entree, let place else { return }
        message = nil
        guard e.approbation == .approuve else {
            message = retire ? Self.phraseRetire : L("« \(s.nom) » n'est plus accepté : reviens en arrière et relis-le.")
            return
        }
        if accueil == .montrer, !place.dejaAuMur {
            if place.pleine { message = place.phrases.first; return }
            // Jugé AVANT d'écrire la clé : un mur qui a changé redemande un regard, pas un trousseau déjà rempli.
            mur.recharger()
            if mur.generation != place.generation { murChange(); return }
        }
        guard let ecrit = ecrireLExemplaire(s) else { return }
        if !place.dejaAuMur || accueil == .ranger {
            switch mur.accueillir(ref, formes: e.formes, plafond: e.plafond, version: e.manifeste?.version, accueil,
                                  attendue: accueil == .montrer ? place.generation : nil) {
            case .ecrit: break
            case .murChange: let rendu = ecrit.reprendre(); murChange(); direLaClePerdue(rendu); return
            case .plein: let rendu = ecrit.reprendre(); proposerLaPlace(); message = L("Ton mur est plein."); direLaClePerdue(rendu); return
            case .echec(let phrase):
                let rendu = ecrit.reprendre()
                // Le mur rendu tel quel a tout de même avancé : sans cela, « Terminer » dirait ensuite qu'il vient de changer.
                proposerLaPlace()
                message = phrase
                direLaClePerdue(rendu)
                return
            }
        }
        if accueil == .montrer, s.manifeste.commandes.contains(where: \.surElement) || issue?.trouvaille?.reponse.commandesRiches.isEmpty == false {
            ajouterUnite(UnitesDuMur.idUnitePagesDePlugin)
        }
        // Le mur est écrit : la note n'a plus rien à défaire.
        plugins.effacerLaNote(s.id)
        plugins.rendreAuMur(s.id)
        parcours?.faire(.termine(accueil == .montrer ? .surLeMur : .range))
        oublierLaSaisie()
        suivi = Suivi()
    }

    private func murChange() {
        proposerLaPlace()
        message = L("Ton mur vient de changer : regarde la nouvelle place, puis touche « Terminer ».")
    }

    private func direLaClePerdue(_ rendu: Bool) {
        guard !rendu else { return }
        message = [message, L("Ta clé d'avant n'a pas pu revenir dans le trousseau : colle-la de nouveau.")].compactMap { $0 }.joined(separator: " ")
    }

    /// Ce que « Terminer » vient d'écrire, et comment le reprendre.
    private struct Ecriture { var reprendre: @MainActor () -> Bool = { true } }

    /// Range la saisie et ses jetons. Rien à écrire pour un plugin que ses valeurs par défaut suffisent à lancer. `nil` : refusé, rien
    /// n'est écrit.
    private func ecrireLExemplaire(_ s: Sujet) -> Ecriture? {
        guard let saisies = brouillon?.saisies, parcours?.aConnecter == true else { return Ecriture() }
        // Le trousseau n'apprend une clé qu'après un essai réussi, ou un « garder quand même ».
        guard issue?.trouvaille != nil || suivi.gardeQuandMeme else { return nil }
        let vide = saisies.values.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if vide, !suivi.exemplaireExistait { return Ecriture() }
        let id = suivi.exemplaire, plugins = plugins, ancien = plugins.exemplaires.de(plugin: s.id).first { $0.id == id }
        let cles = plugins.jetons.sauvegarder(Array(ExemplairePlugin.jetonsSaisis(manifeste: s.manifeste, saisies: saisies).keys),
                                              plugin: s.id, exemplaire: id)
        let verdict = plugins.reglerPourLAjout(plugin: s.id, id: id, saisies: saisies)
        guard verdict.exemplaire != nil else {
            let rendu = cles.remettre()
            parcours?.faire(.retour)
            refuser(verdict.refus)
            direLaClePerdue(rendu)
            return nil
        }
        return Ecriture { plugins.reprendreLAjout(plugin: s.id, id: id, ancien: ancien, jetons: cles) }
    }

    // MARK: Revenir, quitter

    /// Une étape en arrière. La saisie reste, et l'essai réussi avec elle.
    func retour() {
        guard travail != .installation else { return }
        message = nil
        if etape == .connecter { tacheEssai?.cancel(); if travail == .essai { oublierLEssai() } }
        if parcours?.faire(.retour) == true { place = nil }
    }

    private func oublierLaSaisie() {
        saisie += 1
        tacheEssai?.cancel()
        tacheEssai = nil
        brouillon = nil
        issue = nil
        place = nil
    }

    /// Fermer la page, choisir un autre plugin, fermer la fenêtre. Sans effet une fois « Terminer » fait.
    func quitter() async {
        demandes += 1
        await fermer(pour: nil)
    }

    /// `suivant` : le plugin qu'on ouvre à la place ; le module qu'un lien a déjà préparé pour lui est gardé.
    private func fermer(pour suivant: String?) async {
        guard let s = sujet, parcours?.enCours == true else { return }
        numero += 1
        let fait = suivi, parti = travail == .installation
        // La clé d'abord, avant toute attente.
        oublierLaSaisie()
        suivi = Suivi()
        travail = nil
        message = nil
        parcours?.faire(.quitter)
        // Celle du plugin quitté seulement : un lien touché devant cette fiche prépare déjà le suivant.
        if catalogue.preparation?.id == s.id, suivant != s.id { catalogue.oublierPreparation() }
        for nom in fait.note?.connexions ?? [] { plugins.annulerConnexion(plugin: s.id, id: fait.exemplaire, nom: nom) }
        let t = Task { await defaire(s.id, fait, parti: parti) }
        fermetures[s.id] = t
        await t.value
        if fermetures[s.id] == t { fermetures[s.id] = nil }
    }

    private func defaire(_ id: String, _ fait: Suivi, parti: Bool) async {
        for nom in fait.note?.connexions ?? [] { await plugins.deconnecter(plugin: id, id: fait.exemplaire, nom: nom) }
        // Reste d'un « Terminer » que le disque n'a pas laissé reprendre.
        if fait.note?.exemplaireNeuf == true, plugins.exemplaires.de(plugin: id).contains(where: { $0.id == fait.exemplaire }) {
            plugins.retirerExemplaire(plugin: id, id: fait.exemplaire)
        }
        // Une installation encore en route défera son accord, sa note et sa réserve elle-même.
        guard !parti else { return }
        if fait.note != nil { await retirerLAccord(id, neuf: fait.accordDonneIci, rallume: fait.rallumeIci) }
        plugins.rendreAuMur(id)
    }
}

extension ModeleCatalogue {
    /// La fiche de l'index lu et vérifié ; `nil` sans index.
    func ficheLue(_ id: String) -> FicheCatalogue? {
        guard case .lu(let index)? = resultat?.etat else { return nil }
        return index.fiche(id)
    }

    /// La même, si ses mots et son exemple valent pour ce que la carte montre : rien dans le dossier, une version à poser, ou exactement
    /// celle qui y est. Un plugin posé à la main sous le nom d'un autre n'emprunte pas sa présentation. (La grille compare les
    /// empreintes déjà calculées ; le sceau de la fiche, lui, relit le disque.)
    func ficheQuiParle(de id: String) -> FicheCatalogue? {
        guard let f = ficheLue(id) else { return nil }
        guard let e = plugins.entree(id) else { return f }
        switch PropositionCatalogue.proposer(f, installe: installes[id]) {
        case .installer, .miseAJour: return f
        case .aJour, .plusAncienne, .pasDuCatalogue: return f.annonce(e.manifeste, empreinte: e.empreinte) ? f : nil
        }
    }
}

extension FicheCatalogue {
    func annonce(_ m: ManifestePlugin?, empreinte: EmpreintePlugin?) -> Bool {
        guard let m, m == manifeste, let fichiers = empreinte?.fichiers.values, !fichiers.isEmpty else { return false }
        return fichiers.allSatisfy { $0 == sha256 }
    }
}
