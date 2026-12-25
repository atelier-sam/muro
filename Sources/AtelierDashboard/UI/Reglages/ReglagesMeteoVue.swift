import AppKit
import SwiftUI
import MonitorEngine

// Réglages d'un plugin > Météo > Lieu (P3, décision « unités en modules » du 30/11) : la ville dont le mur montre la météo.
//
// Fichier de l'unité météo (publique : il part avec un Dashboard publié). Deux façons de choisir le lieu (1/12) :
//  - par son NOM : des suggestions pendant la frappe (`RechercheLieuModele` → `SuggestionsLieu`, par la recherche du
//    produit) ; un clic, ou ↑ ↓ puis Entrée, choisit ; Échap ferme la liste ;
//  - par la POSITION du Mac (« Utiliser ma position », `PositionLieuModele`, une demande unique à CoreLocation).
// Le lieu choisi s'écrit dans les réglages (`SettingsStore.lieuMeteo`) et le mur relit la météo de ce lieu au tour suivant. Sans
// lieu, la page le dit : la météo n'est pas affichée (jamais une ville devinée).
//
// Mise en page : le bouton « Utiliser ma position » vit sur la ligne du lieu ACTUEL, AU-DESSUS du champ ; la liste des suggestions
// se pose dans la carte, SOUS le champ. Elle ne peut donc jamais recouvrir le bouton, et rien d'important ne la suit (seule la
// phrase de la recherche, qui ne s'affiche que sans liste). Six lieux au plus : la page tient dans la fenêtre sans défiler.
//
// Cette vue ne décide rien : elle dessine les modèles et leur passe les gestes.

struct ReglagesMeteoVue: View {
    @Bindable var settings: SettingsStore
    @State private var recherche: RechercheLieuModele
    @State private var position: PositionLieuModele
    @State private var texte: String
    @Environment(\.jetonsReglages) private var j
    /// Ce que les licences des données demandent de dire ; vide pour un fournisseur qui ne le demande pas.
    private let credits = ProduitDashboard.meteo.credits

    /// - `recherche`, `position` : imposées par les captures (un géocodage, une position FICTIFS) ; nil = celles de l'app.
    init(settings: SettingsStore, recherche: RechercheLieuModele? = nil, position: PositionLieuModele? = nil) {
        self.settings = settings
        let r = recherche ?? RechercheLieuModele()
        _recherche = State(initialValue: r)
        _position = State(initialValue: position ?? PositionLieuModele())
        _texte = State(initialValue: r.saisie)
    }

    /// « 44,52° N · 3,50° E · Europe/Paris » : de quoi reconnaître le lieu choisi parmi des homonymes.
    static func coordonnees(_ l: LieuMeteo) -> String {
        func degres(_ v: Double, _ positif: String, _ negatif: String) -> String {
            String(format: "%.2f° %@", abs(v), v >= 0 ? positif : negatif).replacingOccurrences(of: ".", with: ",")
        }
        let parties = [degres(l.latitude, "N", "S"), degres(l.longitude, "E", "O")] + (l.fuseau.isEmpty ? [] : [l.fuseau])
        return parties.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CarteReglages {
                EtiquetteReglage(titre: L("Lieu"))
                LigneReglage(premiere: true) {
                    if let lieu = settings.lieuMeteo {
                        NomSousReglage(nom: lieu.nom, sous: Self.coordonnees(lieu))
                    } else {
                        NomSousReglage(nom: L("Aucun lieu"), sous: L("La météo n'est pas affichée tant qu'aucun lieu n'est choisi."),
                                       ambre: true, point: true)
                    }
                } droite: {
                    BoutonReglage(titre: position.occupe ? L("Position en cours…") : L("Utiliser ma position")) {
                        position.demander { lieu in choisir(lieu, parPosition: true) }
                    }
                    .disabled(position.occupe)
                    .reglage("meteo.position")
                }
                if let phrase = position.phrase {
                    if position.phraseEstUnEchec {
                        ProblemeReglage(texte: phrase, dansCarte: true)
                    } else {
                        NoteReglage(texte: phrase, dansCarte: true)
                    }
                }
                LigneReglage {
                    NomSousReglage(nom: settings.lieuMeteo == nil ? L("Choisir un lieu") : L("Changer de lieu"),
                                   sous: recherche.aide)
                } droite: {
                    ChampReglage(indication: L("Ville"), texte: $texte, largeur: 220) { _ = toucher(.entree) }
                        // ↑ ↓ et Échap ne concernent la liste que lorsqu'elle est là : sinon la touche reste au champ (`.ignored`).
                        .onKeyPress(.downArrow) { toucher(.bas) ? .handled : .ignored }
                        .onKeyPress(.upArrow) { toucher(.haut) ? .handled : .ignored }
                        .onKeyPress(.escape) { toucher(.echap) ? .handled : .ignored }
                }
                .reglage("meteo.lieu")
                ForEach(Array(recherche.lieux.enumerated()), id: \.element.id) { i, trouve in
                    LigneReglage(gabarit: .liste, choisie: i == recherche.designee,
                                 apresChoisie: recherche.designee.map { i == $0 + 1 } ?? false) {
                        // La précision seule (« Lozère, France ») : le département distingue les homonymes ; six fois
                        // les degrés et « Europe/Paris » n'étaient que du bruit (relecture des captures, 1/12). Les
                        // coordonnées restent sur la ligne du lieu ACTUEL, et sur une suggestion sans précision.
                        NomSousReglage(nom: trouve.lieu.nom,
                                       sous: trouve.precision.isEmpty ? Self.coordonnees(trouve.lieu) : trouve.precision)
                    } droite: {
                        BoutonReglage(titre: L("Choisir"), style: i == recherche.ligneDEntree ? .plein : .doux) {
                            choisir(trouve.lieu)
                        }
                    }
                    .onTapGesture { choisir(trouve.lieu) }
                    .reglage("meteo.choisirLieu")
                }
                if let phrase = recherche.phrase {
                    if recherche.phraseEstUnEchec {
                        ProblemeReglage(texte: phrase, dansCarte: true)
                    } else {
                        NoteReglage(texte: phrase, dansCarte: true)
                    }
                }
            }
            if !credits.isEmpty {
                CarteReglages {
                    EtiquetteReglage(titre: L("D'où viennent les données"))
                    ForEach(Array(credits.enumerated()), id: \.element.id) { i, credit in
                        LigneReglage(premiere: i == 0) {
                            NomSousReglage(nom: credit.phrase, sous: nil)
                        } droite: {
                            HStack(spacing: 8) {
                                ForEach(credit.liens, id: \.adresse) { lien in
                                    BoutonReglage(titre: lien.titre) { NSWorkspace.shared.open(lien.adresse) }
                                }
                            }
                        }
                        .reglage("meteo.credit")
                    }
                }
            }
        }
        .onChange(of: texte) { _, nouveau in recherche.saisir(nouveau) }
    }

    /// Passe une touche à la recherche ; rend true si elle l'a prise (sinon elle reste au champ ou au système).
    @discardableResult
    private func toucher(_ t: SuggestionsLieu.Touche) -> Bool {
        switch recherche.touche(t) {
        case .ignore: return false
        case .gere: return true
        case .choisi(let lieu): choisir(lieu); return true
        }
    }

    private func choisir(_ lieu: LieuMeteo, parPosition: Bool = false) {
        settings.lieuMeteo = lieu
        // Un lieu choisi par son nom rend caduque la phrase « Lieu pris de la position… ».
        if !parPosition { position.oublier() }
        recherche.effacer()
        texte = ""
    }
}
