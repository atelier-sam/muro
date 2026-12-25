// ModeleLicence.swift
//
// L'essai et la licence de ce Mac : UN état, lu par le mur, l'en-tête et les Réglages. Le modèle n'existe que si le produit se
// vend (`ProduitDashboard.vente`). Tant que rien n'est lu (`.inconnu`), le mur reste ouvert.

import AppKit
import Foundation
import MonitorEngine
import Observation
import SystemConfiguration

/// Un endroit où la personne reçoit ses alertes de services.
struct CanalDAlerte {
    let id: String
    /// Vrai si le message est arrivé, ou si la personne n'y attend rien ; faux = à redire au tour suivant.
    let dire: @MainActor () async -> Bool
}

@MainActor @Observable
final class ModeleLicence {
    static let partage: ModeleLicence? = ProduitDashboard.vente.map { vente in
        // Le fichier d'abord : il répond tout de suite, le trousseau peut attendre la personne.
        ModeleLicence(vente: vente, supports: [.fichier(IdentiteProduit.courante.dossierSupport.appending(path: "essai.json")),
                                               .trousseau(compte: "vente")],
                      lectureSeule: ModeBanc.actif, ouvertSansDossier: !ModeBanc.actif || ModeBanc.developpement)
    }

    enum Etat: Equatable {
        case inconnu
        case essai(restants: Int)
        case termine
        case active(finDeCle: String, le: Date?, places: Int = 3)
    }

    /// Ce que la page dit après un geste.
    enum Avis: Equatable { case cleMalFormee, inconnue, coupee, trop, injoignable, liberationImpossible, appareilIllisible }

    let vente: VenteProduit
    private(set) var etat: Etat = .inconnu
    private(set) var avis: Avis?
    /// Toutes les places de la clé sont prises : combien, et par quels Mac.
    private(set) var complete: ClePleine?
    private(set) var enCours = false
    /// Le service a retiré la licence de ce Mac.
    private(set) var retiree = false
    /// La licence gardée est bien signée, mais ne reconnaît pas ce Mac (dossier copié par l'Assistant de migration, carte mère changée).
    private(set) var dUnAutreMac = false
    /// Le champ de la page.
    var cle = CleLicence.prefixe

    /// Le mur s'arrête sur la carte de fin.
    var murArrete: Bool { etat == .termine || etat == .inconnu && !ouvertSansDossier }
    /// La personne n'a plus d'autre recours que d'écrire : clé trop activée, coupée, ou licence retirée.
    var doitEcrire: Bool { avis == .trop || avis == .coupee || retiree }
    /// La pastille de l'en-tête, du 11e au 14e jour : les jours qui restent, sinon `nil`.
    var pastille: Int? { if case .essai(let n) = etat, n < 4 { n } else { nil } }

    @ObservationIgnored private var dossier: DossierVente?
    @ObservationIgnored private var recul = false
    @ObservationIgnored private var boucleEnMarche = false
    /// Où dire, une fois, que les alertes sont en pause. Posé par l'app.
    @ObservationIgnored var canaux: [CanalDAlerte] = []
    /// Appelé quand `murArrete` change, mur ouvert ou fermé : la surveillance s'y accroche (`Surveillance`).
    @ObservationIgnored var quandLeMurChange: (() -> Void)?
    @ObservationIgnored private var annonceEnCours = false
    /// Dans l'ordre de lecture.
    @ObservationIgnored private let exemplaires: [ExemplaireVente]
    /// Ceux où l'on peut écrire : lus, et pas refusés. Un exemplaire refusé porte peut-être la licence, on n'écrit donc pas par-dessus.
    /// Il est relu au prochain lancement ; redemander avant rouvrirait l'invite du trousseau à quelqu'un qui vient de dire non.
    @ObservationIgnored private var ouverts: [ExemplaireVente] = []
    @ObservationIgnored private var lecture: Task<Void, Never>?
    @ObservationIgnored private let service: ServiceLicence
    @ObservationIgnored private let horloge: () -> Date
    @ObservationIgnored private let appareil: String?
    @ObservationIgnored private let nomDuMac: () -> String
    @ObservationIgnored private let ouvrir: (URL) -> Void
    /// Un banc (`ModeBanc`) lit l'essai et la licence, n'écrit rien et ne demande rien au service.
    @ObservationIgnored private let lectureSeule: Bool
    /// Faux pour le banc d'une version publiée : son option de lancement ne doit pas ouvrir le mur à qui n'a rien de lisible.
    @ObservationIgnored private let ouvertSansDossier: Bool

    /// Un appel toutes les dix minutes : assez pour un compte en jours, et c'est le temps qu'un recul doit durer pour compter.
    static let battement: Duration = .seconds(600)
    static let moisDeVerification: TimeInterval = 30 * CompteEssai.jour

    init(vente: VenteProduit, supports: [SupportVente], horloge: @escaping () -> Date = { Date() },
         materiel: String? = AppareilDeVente.materiel(),
         nomDuMac: @escaping () -> String = { SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac" },
         ouvrir: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         lectureSeule: Bool = false, ouvertSansDossier: Bool = true) {
        self.vente = vente
        self.lectureSeule = lectureSeule
        self.ouvertSansDossier = ouvertSansDossier
        exemplaires = supports.map(ExemplaireVente.init)
        service = ServiceLicence(base: vente.service)
        self.horloge = horloge
        appareil = materiel.map { AppareilDeVente.empreinte(produit: vente.produit, materiel: $0) }
        self.nomDuMac = nomDuMac
        self.ouvrir = ouvrir
    }

    /// Un état posé d'avance, qui ne lit ni n'écrit rien : captures et épreuves de rendu.
    static func fige(_ etat: Etat, vente: VenteProduit, complete: ClePleine? = nil, avis: Avis? = nil,
                     retiree: Bool = false, dUnAutreMac: Bool = false) -> ModeleLicence {
        let m = ModeleLicence(vente: vente, supports: [], materiel: nil, ouvrir: { _ in })
        m.etat = etat; m.complete = complete; m.avis = avis; m.retiree = retiree; m.dUnAutreMac = dUnAutreMac
        m.dossier = DossierVente(essai: CompteEssai(debut: Date(timeIntervalSinceReferenceDate: 0)))
        return m
    }

    // MARK: Le temps

    func boucle() async {
        guard !boucleEnMarche else { return }
        boucleEnMarche = true
        defer { boucleEnMarche = false }
        // Sans l'attendre : le trousseau peut rester muet des jours, et les jours lus dans le fichier se comptent quand même.
        Task { await demarrer() }
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.battement)
            guard !Task.isCancelled else { return }
            await battre()
        }
    }

    /// Lit ce qui est gardé, ou commence l'essai. La seconde fois, attend seulement la fin de la première.
    func demarrer() async {
        let enMarche = lecture ?? Task { await lire() }
        lecture = enMarche
        await enMarche.value
    }

    /// Un exemplaire après l'autre, l'état publié dès le premier qui se lit : une invite du trousseau laissée sans réponse
    /// n'ouvre pas un mur dont le fichier dit l'essai fini.
    private func lire() async {
        var gardes: [DossierVente] = []
        for exemplaire in exemplaires {
            let reponse = await exemplaire.lire()
            guard reponse != .refusee else { continue }
            ouverts.append(exemplaire)
            guard case .texte(let texte) = reponse, let lu = DossierVente.lire(texte) else { continue }
            if lectureSeule {
                gardes.append(lu)
                dossier = DossierVente.fusionner(gardes)
                dossier?.essai.rattraper(horloge())
            } else {
                // Avec le dossier du moment : une licence a pu s'activer pendant que le trousseau attendait.
                dossier = DossierVente.fusionner([dossier, lu].compactMap(\.self))
            }
            publier()
        }
        if dossier == nil {
            guard !lectureSeule else { return }   // rien de lisible : l'état reste `.inconnu`, et `ouvertSansDossier` décide
            dossier = DossierVente(essai: CompteEssai(debut: horloge()))
        }
        // Réécrit tout de suite : l'exemplaire manquant est refait, et le compte le plus avancé est dans les deux.
        enregistrer()
        await battre()
    }

    /// Un tour : compter le jour, et demander si la licence vaut toujours : une fois par mois, ou à chaque tour tant qu'une
    /// libération attend sa réponse.
    func battre() async {
        guard var d = dossier else { return }
        let maintenant = horloge()
        guard let licence = licenceValide(d) else {
            let vu = d.essai.dernier
            let observation = d.essai.voir(maintenant, reculConfirme: recul)
            recul = observation == .reculAConfirmer
            // L'heure seule ne s'écrit qu'une fois par heure : le trousseau n'est pas un journal.
            if observation == .change, d.essai.utilises != dossier?.essai.utilises || d.essai.dernier.timeIntervalSince(vu) >= 3600 {
                dossier = d
                enregistrer()
            }
            publier()
            await direLaPause()
            return
        }
        publier()
        // Sans écriture, la question du mois repartirait à chaque lancement du banc.
        guard !lectureSeule else { return }
        let enAttente = d.liberationEnAttente == true
        if !enAttente {
            let derniere = d.verifieeLe ?? .distantPast
            // Une vérification datée du futur (horloge corrigée depuis) ne la repousse pas à jamais.
            guard maintenant.timeIntervalSince(derniere) >= Self.moisDeVerification || derniere > maintenant.addingTimeInterval(CompteEssai.jour)
            else { return }
            dossier?.verifieeLe = maintenant
            enregistrer()
        }
        // La licence a pu être libérée pendant la question.
        guard let vaut = await service.verifier(licence.jeton), dossier?.licence == licence.jeton else { return }
        if vaut {
            // La libération n'est jamais arrivée au service : ce Mac garde sa licence, et un « non » futur sera un vrai retrait.
            // Pas pendant un geste : le service a pu répondre avant de recevoir la nouvelle demande.
            guard enAttente, !enCours else { return }
            dossier?.liberationEnAttente = nil; dossier?.verifieeLe = maintenant
            enregistrer()
            return
        }
        // La personne a libéré ce Mac elle-même : « écris-moi si c'est une erreur » n'a rien à faire là.
        let liberee = dossier?.liberationEnAttente == true
        dossier?.changerLicence(nil, le: maintenant)
        if liberee { avis = nil } else { dossier?.retiree = true }
        enregistrer()
        await battre()
    }

    // MARK: Les gestes

    func acheter() { ouvrir(vente.pageAchat(langue: Traduction.langue.rawValue)) }

    func ecrire() { ouvrir(vente.contact) }

    /// Un lien `muro://licence?cle=…` : remplit le champ et attend le toucher « Activer ». Rend vrai si la page doit s'ouvrir.
    func recevoir(_ url: URL) -> Bool {
        guard let recue = CleLicence.duLien(url, schema: vente.schema) else { return false }
        // Une licence active ne se remplace pas par un lien, et une activation en cours garde sa clé.
        if case .active = etat { return true }
        // Une clé complète déjà écrite non plus : n'importe quelle page web peut ouvrir ce lien, et « Activer » rattacherait ce Mac à
        // la clé d'un autre. Un champ vide ou une clé à moitié tapée se remplit.
        if !enCours, CleLicence.lire(cle) == nil { cle = recue; avis = nil; complete = nil }
        return true
    }

    func activer() async {
        // Un banc n'écrit rien : il prendrait une place de la clé et perdrait la licence.
        guard !enCours, !lectureSeule else { return }
        guard let propre = CleLicence.lire(cle) else { avis = .cleMalFormee; return }
        guard let appareil else { avis = .appareilIllisible; return }
        enCours = true; avis = nil; complete = nil
        defer { enCours = false }
        // Le dossier du fichier suffit : la clé n'attend pas la réponse du trousseau.
        if dossier == nil { await demarrer() }
        switch await service.activer(cle: propre, appareil: appareil, nom: nomDuMac()) {
        case .licence(let jeton):
            guard LicenceSignee.lire(jeton, vente: vente, appareil: appareil) != nil else { avis = .injoignable; return }
            dossier?.changerLicence(jeton, le: horloge())
            dossier?.verifieeLe = horloge(); dossier?.retiree = nil; dossier?.pauseDite = nil
            cle = CleLicence.prefixe
            enregistrer()
            publier()
        case .inconnue: avis = .inconnue
        case .coupee: avis = .coupee
        case .trop: avis = .trop
        case .complete(let pleine): complete = pleine
        case .injoignable: avis = .injoignable
        }
    }

    /// Rend la place de ce Mac. Sans réponse du service la licence reste : sinon la place serait perdue pour la personne.
    func liberer() async {
        guard !enCours, !lectureSeule, let jeton = dossier?.licence else { return }
        enCours = true; avis = nil
        defer { enCours = false }
        // Noté AVANT la demande : la place peut être rendue et la réponse perdue, app fermée comprise. Tant que c'est noté, chaque
        // battement redemande.
        dossier?.liberationEnAttente = true
        enregistrer()
        let rendue = await service.liberer(jeton)
        // Un battement parti entre-temps a pu apprendre la réponse le premier.
        guard dossier?.licence == jeton else { return }
        guard rendue else { avis = .liberationImpossible; return }
        dossier?.changerLicence(nil, le: horloge())
        enregistrer()
        await battre()
    }

    func autreCle() { complete = nil; cle = CleLicence.prefixe }

    // MARK: Interne

    /// Les alertes s'arrêtent avec l'essai, jamais en silence : chaque canal le dit une fois, et réessaie tant qu'il est injoignable.
    private func direLaPause() async {
        // Un banc n'a pas de moteur, et ne retiendrait pas qu'il l'a déjà dit.
        guard murArrete, !annonceEnCours, !lectureSeule else { return }
        annonceEnCours = true
        defer { annonceEnCours = false }
        for canal in canaux where !(dossier?.pauseDite ?? []).contains(canal.id) {
            guard await canal.dire() else { continue }
            // Une licence a pu s'activer pendant l'envoi.
            guard murArrete else { return }
            let dites = dossier?.pauseDite ?? []
            dossier?.pauseDite = dites + [canal.id]
            enregistrer()
        }
    }

    private func licenceValide(_ d: DossierVente) -> LicenceSignee? {
        d.licence.flatMap { LicenceSignee.lire($0, vente: vente, appareil: appareil) }
    }

    private func publier() {
        guard let d = dossier else { return }
        let valide = licenceValide(d), arretAvant = murArrete
        let neuf: Etat = if let l = valide { .active(finDeCle: l.finDeCle, le: d.activeeLe, places: l.places) }
            else if d.essai.termine { .termine } else { .essai(restants: d.essai.restants) }
        if etat != neuf { etat = neuf }
        if retiree != (d.retiree ?? false) { retiree = d.retiree ?? false }
        // Refusée ici mais bonne sans regarder l'appareil : elle est celle d'un autre Mac.
        let autre = valide == nil && d.licence.flatMap { LicenceSignee.lire($0, vente: vente, appareil: nil) } != nil
        if dUnAutreMac != autre { dUnAutreMac = autre }
        if murArrete != arretAvant { quandLeMurChange?() }
    }

    private func enregistrer() {
        guard !lectureSeule, let r = dossier?.revision else { return }
        dossier?.revision = min(r + 1, DossierVente.revisionMax)
        guard let d = dossier else { return }
        derniereEcriture = Task { [ouverts] in for exemplaire in ouverts { await exemplaire.ecrire(d) } }
    }

    /// La dernière écriture partie : une épreuve l'attend avant de relire.
    @ObservationIgnored private(set) var derniereEcriture: Task<Void, Never>?
}
