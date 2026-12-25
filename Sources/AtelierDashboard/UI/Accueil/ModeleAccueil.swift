import Foundation
import Observation
import MonitorEngine

// MARK: - Le modèle de l'accueil (#72, A6) : l'étape, et les portes qu'on APPELLE (jamais réécrites)
//
// - La position : le modèle de lieu de Réglages › Météo (`PositionLieuModele`, porte `FournisseurPosition`, CoreLocation dans
//   `PositionCoreLocation` seulement). Un toucher = une demande unique, comme le bouton des Réglages ; refus ou échec ⇒ le champ
//   ville SUR PLACE (`RechercheLieuModele`, la recherche du produit), jamais un renvoi vers les Réglages.
// - Le calendrier : la porte d'A5 (`FournisseurCalendrier`, `SourceCalendrierMac.partage`), prise au toucher seulement ; le choix
//   « Calendrier du Mac » (`ChoixCalendrierMac`) n'est posé qu'APRÈS l'accès accordé (M14) : un refus ne change aucun réglage.
// - Le mur : une carte n'est posée qu'après un « oui » ABOUTI (`ModeleDispositionMur.poserParLAccueil`, même écriture que
//   l'éditeur) ; « composé » à la fin seulement (`marquerCompose`), ou quand la fenêtre se ferme (`FenetreAccueil`).
//
// Les épreuves passent des doubles pour la position, le géocodage et le calendrier : aucune ne touche CoreLocation ni EventKit.

@MainActor
@Observable
final class ModeleAccueil {
    /// Où en est l'étape Météo.
    enum Meteo: Equatable {
        /// « Utiliser la position du Mac » ou « Taper une ville ».
        case choix
        /// La position est demandée (l'invite de macOS peut être ouverte).
        case position
        /// Le champ ville ; `raison` : pourquoi on y est arrivé sans le choisir (la position refusée, coupée, en échec).
        case ville(raison: String?)
    }

    /// Où en est l'étape Rendez-vous.
    enum RendezVous: Equatable {
        case choix
        /// L'accès est demandé (l'invite de macOS peut être ouverte).
        case demande
        /// macOS n'a pas donné l'accès (refusé, ou restreint par un profil) : la carte reste au bac.
        case refuse(AccesCalendrier)
    }

    let etapes: [EtapeAccueil]
    private(set) var etape: EtapeAccueil
    private(set) var meteo: Meteo = .choix
    private(set) var rendezVous: RendezVous = .choix
    /// L'étape Musique en est à « Afficher les paroles ? ».
    private(set) var demandeLesParoles = false
    private(set) var issues: [EtapeAccueil: IssueAccueil] = [:]
    /// Le nom du lieu choisi pendant l'accueil (pour le récapitulatif).
    private(set) var lieuChoisi: String?
    /// Une carte acceptée qui n'a pas trouvé de place (page 1 pleine) : la phrase du modèle du mur, dite sur l'étape suivante.
    private(set) var phraseRefus: String?
    /// La fin n'a pas pu écrire le mur (M5) : la phrase du modèle du mur (`erreurEcriture`), l'accueil reste ouvert.
    private(set) var erreurEcriture: String?
    /// L'accueil est fermé (M15) : les réponses tardives (position, géocodage, calendrier) sont ignorées.
    private(set) var ferme = false

    /// Les modèles de Réglages › Météo, les mêmes types : un toucher, une demande.
    let position: PositionLieuModele
    let recherche: RechercheLieuModele

    @ObservationIgnored private let mur: ModeleDispositionMur
    @ObservationIgnored private let calendrier: @MainActor () -> any FournisseurCalendrier
    @ObservationIgnored private let choixCalendrier: ChoixCalendrierMac
    @ObservationIgnored private let reglerLieu: @MainActor (LieuMeteo) -> Void
    /// Ce produit demande avant de chercher des paroles, et la personne n'a pas encore répondu.
    @ObservationIgnored private let parolesAChoisir: Bool
    @ObservationIgnored private let repondreAuxParoles: @MainActor (Bool) -> Void
    @ObservationIgnored private let poseParDefaut: (WidgetKind) -> PoseParDefaut?
    @ObservationIgnored private let prixDe: (WidgetKind) -> String?
    /// Ferme la fenêtre (`FenetreAccueil`) ; ouvre le mode « arranger » du mur (`DemandeArrangement`).
    @ObservationIgnored var fermer: @MainActor () -> Void = {}
    @ObservationIgnored var ouvrirArrangement: @MainActor () -> Void = { DemandeArrangement.demander() }

    /// - `presentes`, `poseParDefaut`, `prixDe` : ce que le registre de CE produit déclare (les épreuves le reprennent tel quel).
    /// - `calendrier` : pris au toucher de « Montrer mes rendez-vous » seulement (jamais EventKit pour rien).
    init(mur: ModeleDispositionMur,
         reglerLieu: @escaping @MainActor (LieuMeteo) -> Void,
         parolesAChoisir: Bool = false,
         repondreAuxParoles: @escaping @MainActor (Bool) -> Void = { _ in },
         position: PositionLieuModele = PositionLieuModele(),
         recherche: RechercheLieuModele = RechercheLieuModele(),
         calendrier: @escaping @MainActor () -> any FournisseurCalendrier = { SourceCalendrierMac.partage },
         choixCalendrier: ChoixCalendrierMac = .partage,
         presentes: (WidgetKind) -> Bool = { RegistreModules.module($0) != nil },
         poseParDefaut: @escaping (WidgetKind) -> PoseParDefaut? = { RegistreModules.module($0)?.poseParDefaut },
         prixDe: @escaping (WidgetKind) -> String? = { RegistreModules.module($0)?.reglages.prix }) {
        self.mur = mur
        self.reglerLieu = reglerLieu
        self.parolesAChoisir = parolesAChoisir
        self.repondreAuxParoles = repondreAuxParoles
        self.position = position
        self.recherche = recherche
        self.calendrier = calendrier
        self.choixCalendrier = choixCalendrier
        self.poseParDefaut = poseParDefaut
        self.prixDe = prixDe
        etapes = PlanAccueil.etapes(presentes: presentes)
        etape = etapes.first ?? .fin
    }

    // MARK: Lecture

    var numero: String? { PlanAccueil.numero(etape, dans: etapes) }

    /// Ce que l'étape DEMANDE, en une phrase : celle de la déclaration de l'unité (A4, `ReglagesUnite.prix`), une seule source.
    var prix: String? { etape.kind.flatMap(prixDe) }

    var recapitulatif: [PlanAccueil.LigneRecap] {
        PlanAccueil.recapitulatif(issues, etapes: etapes, lieu: lieuChoisi)
    }

    // MARK: 1. Musique

    func musique(_ oui: Bool) {
        guard oui else { conclure(.musique, .repoussee); return }
        if parolesAChoisir { changer { demandeLesParoles = true } } else { poser(.musique) }
    }

    /// La réponse aux paroles, puis la carte se pose : la musique, elle, est déjà acceptée.
    func paroles(_ oui: Bool) {
        repondreAuxParoles(oui)
        poser(.musique)
    }

    // MARK: 2. Météo

    /// « Utiliser la position du Mac » : la porte existante (une demande unique). Trouvée : le lieu est réglé, l'étape est
    /// finie ; refusée, coupée, en échec : le champ ville, SUR PLACE, avec la raison.
    func utiliserPosition() async {
        guard !ferme, meteo != .position else { return }
        changer { meteo = .position }
        // Une position qui arrive après la fermeture ne règle RIEN (M15) : la personne a quitté l'accueil.
        position.demander { [weak self] lieu in
            guard let self, !self.ferme else { return }
            self.reglerLieu(lieu)
        }
        await position.attendre()
        guard !ferme else { return }
        if case .trouvee(let lieu) = position.etat {
            lieuChoisi = lieu.nom
            meteoRetenue()
        } else {
            changer { meteo = .ville(raison: position.phrase) }
        }
    }

    /// « Taper une ville » : le champ, sans passer par la position.
    func taperUneVille() {
        changer { meteo = .ville(raison: nil) }
    }

    /// Un lieu trouvé par son nom (une suggestion, Entrée) : réglé, l'étape est finie.
    func choisirLieu(_ lieu: LieuMeteo) {
        reglerLieu(lieu)
        lieuChoisi = lieu.nom
        position.oublier()
        recherche.effacer()
        meteoRetenue()
    }

    /// Le lieu est réglé : la carte est posée s'il reste une place. Sans place, l'étape est retenue quand même : la pastille de
    /// l'en-tête montre la météo.
    private func meteoRetenue() {
        mur.poserParLAccueil(.natif(.weather), defaut: poseParDefaut(.weather))
        conclure(.meteo, .retenue)
    }

    /// « Pas de météo » : aucun lieu, la pastille de l'en-tête le dira (« Choisis un lieu »).
    func pasDeMeteo() {
        recherche.effacer()
        conclure(.meteo, .repoussee)
    }

    // MARK: 3. Rendez-vous

    /// « Montrer mes rendez-vous » : demande l'accès (le geste de la personne ouvre l'invite de macOS si personne n'a encore
    /// répondu). Accordé : « Calendrier du Mac » devient une source et la carte est posée ; sinon rien ne change dans les
    /// réglages (M14, revue AVAL #72 : un refus laissait la source choisie, et la tuile disait « non autorisé » à vie), la carte
    /// reste au bac et l'étape le dit.
    func montrerLesRendezVous() async {
        guard !ferme, rendezVous != .demande else { return }
        changer { rendezVous = .demande }
        let acces = await calendrier().demanderAcces()
        // L'accueil fermé pendant l'invite (M15) : la réponse ne choisit rien et ne pose rien.
        guard !ferme else { return }
        if acces == .accorde {
            choixCalendrier.actif = true
            poser(.rendezVous)
        } else {
            issues[.rendezVous] = .repoussee
            changer { rendezVous = .refuse(acces) }
        }
    }

    /// « Plus tard » : la carte attend dans le bac.
    func rendezVousPlusTard() { conclure(.rendezVous, .repoussee) }

    /// Après un refus : l'étape suivante (la carte est déjà notée au bac).
    func continuer() { conclure(etape, issues[etape] ?? .repoussee) }

    // MARK: 4. Fin

    /// « Arranger le mur » : le mur est composé, la fenêtre se ferme et le mur ouvre son mode d'arrangement. Une écriture ratée
    /// garde l'accueil ouvert et la dit (M5).
    func arranger() {
        guard composer() else { return }
        fermer()
        ouvrirArrangement()
    }

    /// « C'est bien comme ça » : le mur est composé, la fenêtre se ferme. Une écriture ratée garde l'accueil ouvert (M5).
    func terminer() {
        guard composer() else { return }
        fermer()
    }

    /// La fenêtre se ferme (bouton rouge, ⌘W, ou la fin) (M15) : les demandes en vol sont annulées et leurs réponses tardives
    /// ignorées. Le géocodage en attente est coupé ; la position, si elle répond, ne règle plus rien.
    func annuler() {
        ferme = true
        recherche.effacer()
    }

    /// Le bouton rouge ou ⌘W (R4) : vrai = la fenêtre peut se fermer (le mur est écrit composé) ; faux = elle reste ouverte et
    /// l'erreur d'écriture est dite à l'étape montrée.
    func fermetureDemandee() -> Bool { composer() }

    /// `marquerCompose`, et sa phrase d'échec si l'écriture n'a pas eu lieu.
    private func composer() -> Bool {
        guard mur.marquerCompose() else {
            erreurEcriture = mur.erreurEcriture ?? L("Le mur n'a pas pu être enregistré.")
            return false
        }
        erreurEcriture = nil
        return true
    }

    // MARK: Interne

    /// Pose la carte de l'étape (un « oui » abouti), puis passe à la suivante. Sans place : la carte reste au bac et la phrase
    /// du mur est dite à l'étape suivante.
    private func poser(_ e: EtapeAccueil) {
        guard let kind = e.kind else { return }
        let posee = mur.poserParLAccueil(.natif(kind), defaut: poseParDefaut(kind))
        conclure(e, posee ? .retenue : .repoussee, refus: posee ? nil : mur.dernierRefus)
    }

    /// `refus` : la phrase d'une pose refusée, dite sur l'étape qui vient (et seulement elle).
    private func conclure(_ e: EtapeAccueil, _ issue: IssueAccueil, refus: String? = nil) {
        issues[e] = issue
        phraseRefus = refus
        let suivante = PlanAccueil.suivante(e, dans: etapes)
        changer { etape = suivante }
    }

    /// Une étape qui en remplace une autre : le contenu se relaie en fondu (la vue pose la remontée sur ce qui arrive).
    private func changer(_ corps: () -> Void) { Mouvement.changer(.fondu, corps) }
}
