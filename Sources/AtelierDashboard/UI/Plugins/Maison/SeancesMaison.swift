import AppKit
import SwiftUI
import MonitorEngine

// MARK: - Les gestes de la page Maison, VIVANTS (V1.7)
//
// Ce fichier branche les machines PURES (`GesteVariateur`, `EnvoiUnique`, `PasThermostat`, `EtatMaison`) sur le doigt, la
// molette, les flèches et le modèle des plugins. Les vues (`TuilesMaisonVives`) ne font que le montrer.
//
// RÈGLE DE MOUVEMENT : chaque mutation passe par `Mouvement.changer(jeton)` (un geste animé) ou, pour le doigt qui tire un
// remplissage, par `Mouvement.sec(raison:)` : le remplissage suit le doigt SANS retard, le ressort ne joue qu'au relâcher.

/// Comment une tuile envoie une commande : son identifiant, la valeur brute du geste (`nil` pour un bouton) et l'entité de
/// l'élément touché (`nil` s'il n'en dit pas). Rend le verdict du modèle (filtre refait au toucher, une requête, plugin relu).
typealias EnvoiCommandeMaison = @MainActor (_ commande: String, _ geste: Double?, _ entite: String?) async -> ModelePlugins.VerdictCommande

// MARK: - L'envoi

/// Une requête à la fois par (élément, commande) ; l'issue décide du sort de la valeur demandée : confirmée (elle attend la
/// réponse suivante du plugin) ou échouée (la tuile revient, se secoue, la phrase parle).
@MainActor
final class EnvoyeurMaison {
    let etat: EtatMaison
    private let envoyer: EnvoiCommandeMaison
    private var enVol = Set<String>()
    /// L'app demandera-t-elle elle-même confirmation pour cette commande sur cette entité (`ModelePlugins.demandera`) ?
    var lHoteDemandera: @MainActor (_ commande: String, _ entite: String?) -> Bool = { _, _ in false }

    init(etat: EtatMaison, envoyer: @escaping EnvoiCommandeMaison) {
        self.etat = etat
        self.envoyer = envoyer
    }

    /// Vrai quand aucune requête n'est en vol pour cette commande de cet élément : sinon le toucher est IGNORÉ (ni valeur
    /// demandée, ni secousse : le modèle refuserait de toute façon la seconde requête).
    func estLibre(_ id: String, _ commande: String) -> Bool { !enVol.contains("\(id)|\(commande)") }

    /// Envoie UNE fois ; `true` = le serveur a répondu 2xx.
    /// `surcharge` : la clé de la valeur demandée d'un contrôle d'accessoire (`ValeurDemandee.cle`) ; `nil` = celle de l'élément.
    @discardableResult
    func lancer(id: String, entite: String?, commande: String, geste: Double?, surcharge: String? = nil) async -> Bool {
        let cle = "\(id)|\(commande)"
        enVol.insert(cle)
        defer { enVol.remove(cle) }
        let verdict = await envoyer(commande, geste, entite)
        switch verdict {
        case .envoyee:
            etat.confirmer(id: id, cle: surcharge)
            // Un plugin muet ne fige pas la lampe : la surcharge cède au bout de `delaiMax`, même sans nouvelle réponse.
            Task { @MainActor [etat] in
                try? await Task.sleep(for: .seconds(SurchargeMaison.delaiMax + 0.1))
                etat.purgerLesPerimees()
            }
            return true
        case .annulee:
            // La personne vient de dire non : la valeur d'avant revient au ressort, sans secousse ni phrase.
            Mouvement.changer(.carte) { etat.annuler(id: surcharge ?? id) }
            return false
        case .refusee, .echec:
            // Le retour de la valeur d'avant est un ressort (`carte`) ; la secousse a sa propre transaction (`SecousseModifier`).
            Mouvement.changer(.carte) { etat.echouer(id: id, cle: surcharge, phrase: verdict.phrase ?? L("La commande n'a pas abouti.")) }
            return false
        }
    }
}

// MARK: - Le relais clavier et molette

/// Le survol d'une tuile qui se règle : la molette et les flèches haut/bas la règlent (±5 %), Échap annule. Un seul relais
/// pour tout le mur : il n'a qu'une tuile survolée, et le moniteur de molette du mur (`WheelNav`) lui passe la main AVANT de
/// changer de page (une molette sur une lampe ne tourne pas la page).
@MainActor
final class RelaisMaison {
    static let partage = RelaisMaison()

    struct Cible {
        let molette: (Double) -> Void
        let fleche: (_ haut: Bool) -> Void
        /// Vrai si un geste était en cours et vient d'être annulé.
        let echap: () -> Bool
    }

    private var survolee: (id: String, cible: Cible)?
    private var jetonClavier: Any?
    /// Coupé pendant que le mur s'arrange (#72) : les flèches et la molette sont à l'arrangeur, jamais à une lampe restée
    /// survolée sous lui (l'arrangeur couvre le mur, mais la tuile d'en dessous garde son survol).
    var coupe = false

    func survol(_ id: String, entre: Bool, cible: @autoclosure () -> Cible) {
        if entre {
            survolee = (id, cible())
            installerClavier()
        } else if survolee?.id == id {
            survolee = nil
            retirerClavier()
        }
    }

    /// Une molette verticale sur une tuile qui se règle : consommée (`true`), la page ne tourne pas. Une molette horizontale
    /// reste au mur.
    func molette(dx: CGFloat, dy: CGFloat, precis: Bool) -> Bool {
        guard !coupe, let c = survolee?.cible, abs(dy) > abs(dx) else { return false }
        // Un cran de souris vaut 1 ; un trackpad donne des points : `seuilMolette` points font un cran de 5 %.
        let delta = Double(dy) * (precis ? 1 : GesteVariateur.seuilMolette)
        c.molette(delta)
        return true
    }

    private func installerClavier() {
        guard jetonClavier == nil else { return }
        jetonClavier = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            // Rendre un Bool (Sendable) et non l'événement : `NSEvent` n'est pas Sendable.
            let consommee = MainActor.assumeIsolated { RelaisMaison.partage.touche(e) }
            return consommee ? nil : e
        }
    }

    private func retirerClavier() {
        if let j = jetonClavier { NSEvent.removeMonitor(j); jetonClavier = nil }
    }

    /// `true` = la touche est pour la tuile survolée et ne va pas plus loin.
    private func touche(_ e: NSEvent) -> Bool {
        guard !coupe, let c = survolee?.cible else { return false }
        // Un champ de texte actif garde ses flèches.
        if NSApp.keyWindow?.firstResponder is NSText { return false }
        let lourds: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        guard e.modifierFlags.intersection(.deviceIndependentFlagsMask).isDisjoint(with: lourds) else { return false }
        switch e.keyCode {
        case 126: c.fleche(true); return true
        case 125: c.fleche(false); return true
        case 53: return c.echap()
        default: return false
        }
    }
}

// MARK: - Une séance de réglage : lampe ou volet

/// Le geste d'UNE tuile qui a un niveau (lampe, volet) : la machine pure, l'envoi un à la fois, l'optimisme. `@Observable`
/// pour que la vue relise la phase et le niveau ; les tâches de l'envoi tiennent l'objet, pas une copie de la vue.
@MainActor @Observable
final class SeanceNiveau {
    private(set) var geste: GesteVariateur
    let id: String
    /// L'entité de l'élément DESSINÉ quand la séance est née : c'est elle qui part, quoi que dise une réponse arrivée depuis.
    /// Une tuile dont l'entité change a une autre identité (`MaisonVue`), donc une autre séance.
    let entite: String?
    let volet: Bool

    @ObservationIgnored private var envoi = EnvoiUnique<Int>()
    @ObservationIgnored private let etat: EtatMaison
    @ObservationIgnored private let envoyeur: EnvoyeurMaison
    @ObservationIgnored private var epoque = 0
    @ObservationIgnored private var basculerCommande: String?
    @ObservationIgnored private var reglerCommande: String?
    @ObservationIgnored private var allume = false
    @ObservationIgnored private var niveau = 0
    @ObservationIgnored private var doigtPose = false

    init(id: String, entite: String?, hauteur: Double, pas: Int, niveau: Int, volet: Bool, envoyeur: EnvoyeurMaison) {
        self.id = id
        self.entite = entite
        self.volet = volet
        self.envoyeur = envoyeur
        self.etat = envoyeur.etat
        self.niveau = niveau
        geste = GesteVariateur(niveau: niveau, hauteur: hauteur, pas: pas)
    }

    /// L'horloge des gestes : monotone (`systemUptime`), jamais l'heure murale qu'un réglage d'horloge ferait sauter.
    static var maintenant: Double { ProcessInfo.processInfo.systemUptime }

    /// Ce que la vue sait de l'élément à cet instant (l'élément PROJETÉ : la valeur demandée comprise).
    func synchroniser(commandes: (basculer: String?, regler: String?), niveau: Int, allume: Bool, epoque: Int) {
        basculerCommande = commandes.basculer
        reglerCommande = commandes.regler
        self.niveau = niveau
        self.allume = allume
        self.epoque = epoque
        geste.poser(niveau: niveau)
    }

    /// Le niveau du curseur d'une lampe détaillée tant que le doigt le tient.
    private(set) var curseurNiveau: Int?

    /// Le niveau à montrer : celui du curseur ou du geste tant qu'un geste est en cours, sinon celui de l'élément projeté.
    func niveauAffiche(projete: Int) -> Int {
        curseurNiveau ?? (geste.phase == .repos ? projete : geste.niveau)
    }

    // MARK: Le curseur (variante détaillée)

    /// Le doigt tient le curseur à `x` sur `largeur` points : le niveau le suit sans retard, rien ne part avant le relâcher.
    func curseur(x: Double, largeur: Double, pas: Int) {
        let n = PlanMaison.niveauSurCurseur(x: x, largeur: largeur, pas: pas)
        guard n != curseurNiveau else { return }
        sansRessort {
            self.curseurNiveau = n
            self.etat.montrer(self.id, niveau: n)
        }
    }

    func curseurFini() {
        guard let n = curseurNiveau else { return }
        Mouvement.changer(.petit) {
            curseurNiveau = nil
            etat.montrer(id, niveau: nil)
            if n != niveau { demanderNiveau(n) }
        }
    }

    /// Un toucher court posé d'un coup (la variante interrupteur d'une lampe : pas de réglage).
    func toucherCourt() { basculer() }

    // MARK: Le doigt

    /// Le doigt se pose, ou bouge, à la hauteur `y` de la tuile.
    func doigt(y: Double) {
        let t = Self.maintenant
        if !doigtPose {
            doigtPose = true
            appliquer(sec: true) { $0.toucher(t: t, y: y) }
            return
        }
        // L'appui long a pu mûrir entre deux évènements : la tuile se soulève au ressort, pas d'un coup.
        if let e = geste.echeance, t >= e { appliquer(jeton: .petit) { $0.battement(t: t) } }
        appliquer(sec: true) { $0.deplacer(t: t, y: y) }
    }

    func doigtLeve() {
        guard doigtPose else { return }
        doigtPose = false
        let t = Self.maintenant
        appliquer(jeton: .petit) { $0.relacher(t: t) }
    }

    /// Le battement de la minuterie à coup unique (appui long, calme de la molette).
    func battement() {
        let t = Self.maintenant
        appliquer(jeton: .petit) { $0.battement(t: t) }
    }

    func molette(_ delta: Double) {
        let t = Self.maintenant
        appliquer(jeton: .reglage) { $0.molette(t: t, delta: delta); return .rien }
    }

    func fleche(haut: Bool) {
        let t = Self.maintenant
        appliquer(jeton: .reglage) { $0.fleche(t: t, haut: haut); return .rien }
    }

    /// Échap : la valeur d'avant revient, rien ne part. Vrai si un geste était en cours.
    func echap() -> Bool {
        guard geste.phase != .repos, geste.phase != .termine else { return false }
        appliquer(jeton: .reglage) { $0.echap(); return .rien }
        return true
    }

    // MARK: Mutation

    private func appliquer(sec: Bool = false, jeton: Mouvement.Jeton = .petit,
                           _ f: @escaping (inout GesteVariateur) -> GesteVariateur.Sortie) {
        var sortie = GesteVariateur.Sortie.rien
        let corps = {
            var g = self.geste
            sortie = f(&g)
            self.geste = g
            // Les voisines s'atténuent pendant que celle-ci est soulevée, dans la MÊME transaction (même ressort) ; le halo
            // et la lueur de la page suivent le niveau montré.
            self.etat.lever(self.id, g.estEnReglage)
            self.etat.montrer(self.id, niveau: g.phase == .repos ? nil : g.niveau)
        }
        if sec { sansRessort(corps) } else { Mouvement.changer(jeton, corps) }
        traiter(sortie)
    }

    /// LE `Mouvement.sec` de la page Maison (un seul, compté par `GardeMouvementTests`) : le doigt qui tire un remplissage.
    private func sansRessort(_ corps: @escaping () -> Void) {
        Mouvement.sec(raison: "Maison : le remplissage suit le doigt sans retard, le ressort ne joue qu'au relâcher", corps)
    }

    private func traiter(_ sortie: GesteVariateur.Sortie) {
        switch sortie {
        case .rien: break
        case .basculer: basculer()
        case .envoyer(let n): demanderNiveau(n)
        }
    }

    // MARK: Envois

    /// Un toucher court : la lampe s'allume ou s'éteint (le volet s'ouvre ou se ferme), le remplissage monte au ressort
    /// `carte` et le halo s'allume avec lui (même transaction).
    private func basculer() {
        let cible = !allume
        if let cmd = basculerCommande {
            guard envoyeur.estLibre(id, cmd) else { return }
            Mouvement.changer(.carte) {
                etat.demander(volet ? .niveau(cible ? 100 : 0) : .allume(cible), pour: id, epoque: epoque)
            }
            Task { await envoyeur.lancer(id: id, entite: entite, commande: cmd, geste: nil) }
        } else if let cmd = reglerCommande {
            // Pas de bouton de bascule : on règle au plein, ou à zéro.
            let n = cible ? (niveau > 0 ? niveau : 100) : 0
            guard envoyeur.estLibre(id, cmd) else { return }
            Mouvement.changer(.carte) { etat.demander(.niveau(n), pour: id, epoque: epoque) }
            Task { await envoyeur.lancer(id: id, entite: entite, commande: cmd, geste: Double(n)) }
        }
    }

    /// Une valeur de réglage : elle s'affiche tout de suite, elle part tout de suite si rien n'est en vol, sinon elle prend
    /// la place de l'attente.
    private func demanderNiveau(_ n: Int) {
        guard let cmd = reglerCommande else { return }
        etat.demander(.niveau(n), pour: id, epoque: epoque)
        guard let partir = envoi.demander(n) else { return }
        Task { await boucle(commande: cmd, premier: partir) }
    }

    private func boucle(commande: String, premier: Int) async {
        var suivant: Int? = premier
        while let n = suivant {
            let ok = await envoyeur.lancer(id: id, entite: entite, commande: commande, geste: Double(n))
            if !ok {
                // Un échec vide l'attente : la valeur d'avant est celle du plugin, la lampe n'en repart pas.
                _ = envoi.terminer()
                envoi = EnvoiUnique<Int>()
                geste.poser(niveau: niveau)
                return
            }
            suivant = envoi.terminer()
        }
    }
}

// MARK: - Interrupteur et scène

/// Un toucher sur un interrupteur ou sur le bouton d'une scène : la valeur demandée s'affiche, la requête part UNE fois.
@MainActor
final class SeanceBouton {
    let id: String
    /// L'entité de l'élément DESSINÉ quand la séance est née : c'est elle qui part, quoi que dise une réponse arrivée depuis.
    /// Une tuile dont l'entité change a une autre identité (`MaisonVue`), donc une autre séance.
    let entite: String?
    private let etat: EtatMaison
    private let envoyeur: EnvoyeurMaison

    init(id: String, entite: String?, envoyeur: EnvoyeurMaison) {
        self.id = id
        self.entite = entite
        self.envoyeur = envoyeur
        self.etat = envoyeur.etat
    }

    /// L'interrupteur bascule : la pastille glisse au ressort `petit`.
    func basculer(commande: String, allume: Bool, epoque: Int) {
        guard envoyeur.estLibre(id, commande) else { return }
        Mouvement.changer(.petit) { etat.demander(.allume(!allume), pour: id, epoque: epoque) }
        Task { await envoyeur.lancer(id: id, entite: entite, commande: commande, geste: nil) }
    }

    /// Le bouton d'une scène : l'onde part du point touché, l'ancienne scène se vide, UN ressort pour les deux (`carte`).
    func lancerScene(commande: String, origine: CGPoint, epoque: Int) {
        guard envoyeur.estLibre(id, commande) else { return }
        Mouvement.changer(.carte) {
            etat.lancerOnde(tuile: id, commande: commande, origine: origine)
            etat.demander(.scene(commande), pour: id, epoque: epoque)
        }
        // Le relevé des couleurs s'ouvre AU TOUCHER, avant l'envoi : la relecture immédiate qui suit l'envoi arrive avant que
        // `lancer` ne rende la main. Une scène qui échoue n'a rien changé : son relevé se ferme.
        etat.sceneLancee(id: id, commande: commande)
        Task { [etat, id] in
            if await envoyeur.lancer(id: id, entite: entite, commande: commande, geste: nil) == false { etat.sceneEchouee(id: id, commande: commande) }
        }
    }
}

// MARK: - Une séance de thermostat

/// Les pas − / + d'un thermostat : la consigne se déplace tout de suite (au ressort `reglage`), l'envoi part quand les appuis
/// se calment, un à la fois. La consigne demandée vit dans `EtatMaison` (valeur demandée, comme pour une lampe) : la vue la
/// relit par l'élément projeté, et le pas suivant part de CELLE-LÀ.
@MainActor @Observable
final class SeanceConsigne {
    let id: String
    /// L'entité de l'élément DESSINÉ quand la séance est née : c'est elle qui part, quoi que dise une réponse arrivée depuis.
    /// Une tuile dont l'entité change a une autre identité (`MaisonVue`), donc une autre séance.
    let entite: String?
    @ObservationIgnored private var envoi = EnvoiUnique<Double>()
    @ObservationIgnored private let etat: EtatMaison
    @ObservationIgnored private let envoyeur: EnvoyeurMaison
    @ObservationIgnored private var epoque = 0
    @ObservationIgnored private var commande: String?
    @ObservationIgnored private var attente: Task<Void, Never>?

    /// Le calme d'appuis avant l'envoi : le même que celui de la molette d'une lampe.
    static let calme: Duration = .milliseconds(Int(GesteVariateur.calmeClavier * 1000))

    init(id: String, entite: String?, envoyeur: EnvoyeurMaison) {
        self.id = id
        self.entite = entite
        self.envoyeur = envoyeur
        self.etat = envoyeur.etat
    }

    func synchroniser(commande: String?, epoque: Int) {
        self.commande = commande
        self.epoque = epoque
    }

    /// Un pas depuis la consigne MONTRÉE (`courante` : l'élément projeté, valeur demandée comprise).
    func pas(haut: Bool, courante: Double, bornes: BornesRiche) {
        let cible = PasThermostat.apres(courante, haut: haut, min: bornes.min, max: bornes.max, pas: bornes.pas)
        guard cible != courante else { return }
        Mouvement.changer(.reglage) { etat.demander(.consigne(cible), pour: id, epoque: epoque) }
        attente?.cancel()
        attente = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.calme)
            guard !Task.isCancelled, let self else { return }
            self.partir(cible)
        }
    }

    private func partir(_ valeur: Double) {
        guard let cmd = commande, let maintenant = envoi.demander(valeur) else { return }
        Task { await boucle(commande: cmd, premier: maintenant) }
    }

    private func boucle(commande: String, premier: Double) async {
        var suivant: Double? = premier
        while let v = suivant {
            let ok = await envoyeur.lancer(id: id, entite: entite, commande: commande, geste: v)
            if !ok {
                // `lancer` a déjà rendu la valeur d'avant (ressort `carte`) ; l'attente est vidée.
                envoi = EnvoiUnique<Double>()
                return
            }
            suivant = envoi.terminer()
        }
    }
}

// MARK: - Une séance d'accessoire

/// Les contrôles d'UN accessoire (V1.7 bis) : bascule, valeur bornée, choix, action (avec sa confirmation). Chaque contrôle a
/// SA valeur demandée (`ValeurDemandee.controle`, clé « id|commande ») : deux contrôles du même accessoire ne se recouvrent pas.
/// Une requête à la fois par commande (`EnvoyeurMaison`), la dernière valeur d'un curseur gagne (`EnvoiUnique`).
@MainActor @Observable
final class SeanceAccessoire {
    let id: String
    /// L'entité de l'élément DESSINÉ quand la séance est née : c'est elle qui part, quoi que dise une réponse arrivée depuis.
    /// Une tuile dont l'entité change a une autre identité (`MaisonVue`), donc une autre séance.
    let entite: String?
    /// L'action armée (« Confirmer ? »), à relire par la vue.
    private(set) var confirmation = PlanAccessoire.Confirmation()
    /// La valeur que le doigt montre sur le curseur de chaque commande, tant qu'il le tient.
    private(set) var glisse: [String: Double] = [:]

    @ObservationIgnored private var envois: [String: EnvoiUnique<Double>] = [:]
    @ObservationIgnored private let etat: EtatMaison
    @ObservationIgnored private let envoyeur: EnvoyeurMaison
    @ObservationIgnored private var epoque = 0

    init(id: String, entite: String?, envoyeur: EnvoyeurMaison) {
        self.id = id
        self.entite = entite
        self.envoyeur = envoyeur
        self.etat = envoyeur.etat
    }

    func synchroniser(epoque: Int) { self.epoque = epoque }

    // MARK: Bascule et choix

    /// La bascule passe à `!actif` : la pastille glisse au ressort `petit`, la requête part UNE fois.
    func basculer(commande: String, actif: Bool) {
        guard envoyeur.estLibre(id, commande) else { return }
        let demande = ValeurDemandee.controle(commande: commande, .bascule(!actif))
        Mouvement.changer(.petit) { etat.demander(demande, pour: id, epoque: epoque) }
        let cle = demande.cle(pour: id)
        Task { await envoyeur.lancer(id: id, entite: entite, commande: commande, geste: nil, surcharge: cle) }
    }

    /// Une option du choix : elle devient la choisie tout de suite (fondu court), la requête part UNE fois.
    func choisir(commande: String) {
        guard envoyeur.estLibre(id, commande) else { return }
        let demande = ValeurDemandee.controle(commande: commande, .choix)
        Mouvement.changer(.fonduCourt) { etat.demander(demande, pour: id, epoque: epoque) }
        let cle = demande.cle(pour: id)
        Task { await envoyeur.lancer(id: id, entite: entite, commande: commande, geste: nil, surcharge: cle) }
    }

    // MARK: Valeur bornée

    /// Le doigt tient la piste à `x` sur `largeur` points : la valeur le suit SANS retard (rien n'est animé : aucune transaction
    /// ne porte ce changement), rien ne part avant le relâcher.
    func tirer(commande: String, x: Double, largeur: Double, bornes: BornesRiche) {
        let v = PlanAccessoire.valeurSurPiste(x: x, largeur: largeur, bornes: bornes)
        guard glisse[commande] != v else { return }
        glisse[commande] = v
    }

    /// Le doigt est levé : la valeur tenue part, la piste revient au ressort `petit` à la valeur demandée.
    func relacher(commande: String, courante: Double) {
        guard let v = glisse[commande] else { return }
        Mouvement.changer(.petit) {
            glisse[commande] = nil
            guard v != courante else { return }
            etat.demander(.controle(commande: commande, .valeur(v)), pour: id, epoque: epoque)
        }
        guard v != courante else { return }
        var envoi = envois[commande] ?? EnvoiUnique<Double>()
        let partir = envoi.demander(v)
        envois[commande] = envoi
        guard let premier = partir else { return }
        Task { await boucle(commande: commande, premier: premier) }
    }

    /// Échap pendant le glissé : la valeur d'avant revient, rien ne part.
    func annuler(commande: String) {
        guard glisse[commande] != nil else { return }
        Mouvement.changer(.petit) { glisse[commande] = nil }
    }

    private func boucle(commande: String, premier: Double) async {
        var suivant: Double? = premier
        let cle = ValeurDemandee.controle(commande: commande, .valeur(premier)).cle(pour: id)
        while let v = suivant {
            let ok = await envoyeur.lancer(id: id, entite: entite, commande: commande, geste: v, surcharge: cle)
            if !ok {
                // `lancer` a déjà rendu la valeur d'avant ; l'attente est vidée.
                envois[commande] = EnvoiUnique<Double>()
                return
            }
            var envoi = envois[commande] ?? EnvoiUnique<Double>()
            suivant = envoi.terminer()
            envois[commande] = envoi
        }
    }

    // MARK: Action

    /// Un toucher sur un bouton d'action : sans confirmation il part ; avec, le premier toucher l'ARME (« Confirmer ? »), le
    /// second, dans les `delai` secondes et sur le même bouton, l'envoie.
    func toucherAction(commande: String, confirmer: Bool, maintenant: Date = Date()) {
        var c = confirmation
        // Une seule question par geste : quand l'app pose la sienne, celle du plugin s'efface.
        let decision = c.toucher(commande: commande, confirmer: confirmer && !envoyeur.lHoteDemandera(commande, entite), maintenant: maintenant)
        Mouvement.changer(.petit) { confirmation = c }
        guard decision == .envoyer, envoyeur.estLibre(id, commande) else { return }
        Task { await envoyeur.lancer(id: id, entite: entite, commande: commande, geste: nil, surcharge: nil) }
    }

    /// Le silence a désarmé l'action (réveil à `Confirmation.echeance`).
    func expirer(maintenant: Date = Date()) {
        guard let e = confirmation.echeance, maintenant >= e else { return }
        var c = confirmation
        c.desarmer()
        Mouvement.changer(.fonduCourt) { confirmation = c }
    }
}
