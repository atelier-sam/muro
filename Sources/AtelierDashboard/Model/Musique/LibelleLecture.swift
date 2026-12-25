import Foundation
import MonitorEngine
import SwiftUI

// Le petit titre de la musique : « EN LECTURE · Salon », « À L'ÉCOUTE · Spotify », « EN PAUSE », « MUSIQUE ».
//
// Pourquoi UNE fonction (diagnostic du 27/11, constaté vide sur le mur) : le badge de l'Ambient et le héros de la
// tuile écrivaient chacun « … · \(now.device) » à la main, et `device` n'était rempli nulle part : le libellé finissait
// sur un point suivi de RIEN. Chaque vue avait sa propre formule, aucune ne se gardait du vide.
//
// Règle : après le point, le NOM d'où vient le son. L'appareil quand la source le dit (l'API Web de Spotify : « Salon »,
// « Mac mini du bureau »), sinon la source elle-même (« Spotify », « Le Mac », le nom du plugin). Jamais un point suivi de
// rien : si même la source n'a pas de nom, le libellé s'arrête au mot. La tuile, ses formes compactes et l'Ambient lisent
// toutes cette fonction ; aucune ne recompose le libellé.
extension NowPlaying {
    /// Il y a une position à montrer : un morceau est là, ou le son joue sans que la source donne son titre. Sans cela
    /// (rien en lecture, source en panne, premier relevé pas encore arrivé), le mur montrait « En pause » et une barre à
    /// 0:00, comme un morceau qu'on aurait arrêté (25/12).
    var aUneProgression: Bool { !sourceEnPanne && (isPlaying || EtatLecture(self).titre) }
}

extension View {
    /// La barre et ses temps gardent leur PLACE (rien ne saute quand un morceau arrive) mais ne se voient ni ne se
    /// touchent tant qu'il n'y a pas de position.
    func seulementAvecMorceau(_ now: NowPlaying) -> some View {
        opacity(now.aUneProgression ? 1 : 0).allowsHitTesting(now.aUneProgression).accessibilityHidden(!now.aUneProgression)
    }
}

enum LibelleLecture {

    /// Les deux tournures de l'écran quand ça joue : le badge du lecteur plein cadre et le petit titre de la tuile.
    enum Tournure: Equatable {
        case enLecture
        case aLEcoute

        var mot: String {
            switch self {
            case .enLecture: L("En lecture")
            case .aLEcoute: L("À l'écoute")
            }
        }
    }

    /// Le mot seul, en minuscules sauf l'initiale (« À l'écoute », « En pause », « Musique ») : la petite case écrit ainsi.
    /// Une source en panne n'est pas « en pause », et un mur sans morceau non plus : le petit titre dit « Musique » (V1 §1.5).
    static func mot(_ tournure: Tournure, now: NowPlaying) -> String {
        if !now.aUneProgression { return L("Musique") }
        return now.isPlaying ? tournure.mot : L("En pause")
    }

    /// D'où vient le son : l'appareil s'il est connu, sinon le nom de la source. Vide seulement si les deux le sont.
    static func provenance(appareil: String, source: String) -> String {
        let a = appareil.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? source.trimmingCharacters(in: .whitespacesAndNewlines) : a
    }

    /// Le libellé, en capitales. La provenance n'accompagne que « en lecture » : ni une pause ni une source en panne n'ont
    /// d'appareil à nommer. `avecProvenance: false` pour les formes compactes (une ligne sans place pour le nom).
    static func etiquette(_ tournure: Tournure, now: NowPlaying, avecProvenance: Bool = true) -> String {
        let base = mot(tournure, now: now)
        guard avecProvenance, !now.sourceEnPanne, now.isPlaying else { return base.uppercased() }
        let d = provenance(appareil: now.device, source: now.sourceNom)
        return d.isEmpty ? base.uppercased() : "\(base) · \(d)".uppercased()
    }

    // MARK: La tuile héros (maquette « la pochette donne le ton », 30/11)

    /// La ligne de source de la tuile, en minuscules et sans point médian : « Sur Spotify, depuis Nuit » remplace
    /// « À L'ÉCOUTE · SPOTIFY » et « Depuis · Nuit ». Même règle de provenance que `etiquette` (l'appareil s'il est connu,
    /// sinon la source) ; une source sans playlist s'arrête au lieu (« Sur Spotify », « Sur le Mac », « Sur Radio du
    /// salon »). En pause : « En pause sur … ». Une source en panne : « Musique » (sa phrase est dans la tuile, dessous).
    /// Jamais une virgule suivie de rien, jamais « Sur » suivi de rien.
    static func ligneSource(now: NowPlaying) -> String {
        if !now.aUneProgression { return L("Musique") }
        let lieu = lieu(now)
        guard now.isPlaying else { return lieu.isEmpty ? L("En pause") : L("En pause sur \(lieu)") }
        var ligne = lieu.isEmpty ? L("En lecture") : L("Sur \(lieu)")
        if let pl = now.playlist?.trimmingCharacters(in: .whitespacesAndNewlines), !pl.isEmpty { ligne += L(", depuis \(pl)") }
        return ligne
    }

    /// Le lieu du son dans une phrase : « Spotify », « le Mac » (l'article en minuscule au milieu d'une phrase),
    /// « Salon ». La lecture de Spotify vue par le Mac parce que Spotify ne répond pas se dit en entier.
    static func lieu(_ now: NowPlaying) -> String {
        let d = provenance(appareil: now.device, source: now.sourceNom)
        if d == ArbitreMusique.libelleSpotifyEnPanne { return L("le Mac, \(d)") }
        if d == nomDeSource(.macSysteme) { return L("le Mac") }
        return d
    }

    /// Le temps RESTANT, à droite de la barre : « −2:37 » (signe moins typographique). La position est relue de la
    /// progression (celle que l'écran dessine) ; les secondes sont tronquées comme le temps écoulé, pour que écoulé + restant
    /// fasse la durée. Durée inconnue (un flux) : rien.
    static func tempsRestant(now: NowPlaying) -> String? {
        let duree = now.durationSeconds
        guard duree.isFinite, duree > 0 else { return nil }
        let position = Int(max(0, min(1, now.progress)) * duree + 1e-6)
        return "−" + LectureEnCours.minutesSecondes(Double(max(0, Int(duree) - position)))
    }

    /// Le nom court d'une source, quand elle ne dit pas l'appareil. Pour un plugin, le nom de son manifeste (`nomPlugin`),
    /// à défaut celui de son dossier : jamais la clé brute « radio#principal ».
    static func nomDeSource(_ id: IdentifiantSource, nomPlugin: String? = nil) -> String {
        switch id {
        case .spotify: return "Spotify"
        case .macSysteme: return L("Le Mac")
        case .plugin(let cle):
            let nom = nomPlugin?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return nom.isEmpty ? IdentifiantSource.nomDeRepli(cle: cle) : nom
        }
    }
}
