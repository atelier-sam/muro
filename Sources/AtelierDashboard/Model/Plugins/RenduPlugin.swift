import AppKit
import Foundation
import SwiftUI
import MonitorEngine

// MARK: - `AtelierDashboard --render-plugin` : l'aperçu d'un plugin, par le MÊME dessin que le mur
//
// Un auteur de plugin veut voir sa carte avant de demander quoi que ce soit à qui que ce soit. Le SDK (`dashboard-plugin
// render`) n'a pas de moteur de dessin : il demande à l'hôte, qui dessine avec `CartePluginVue`, donc avec les
// MÊMES composants, polices et couleurs que le mur.
//
// Ce mode est un OUTIL, pas un second Dashboard. Quatre garanties, toutes testées :
//
//  1. Il ne LANCE jamais le plugin et ne lit jamais son transport : il lit deux fichiers (le manifeste, une réponse)
//     que l'appelant lui donne. La réponse est celle que l'appelant a produite (`dashboard-plugin run`).
//  2. Il ne touche NI le registre des approbations, NI les préférences, NI le dossier des plugins de la personne :
//     aucun `ModelePlugins`, aucun `UserDefaults`. Le plugin est dessiné « comme s'il était approuvé » : l'aperçu
//     n'approuve rien.
//  3. Il rend un PNG et quitte : pas de fenêtre, pas de moteur de surveillance, pas de réseau.
//  4. Il dit pourquoi il refuse (la phrase du contrat, en français) et sort avec un code qui le distingue d'un
//     mauvais appel : 64 usage, 65 manifeste ou réponse refusés, 73 écriture impossible.

/// Pourquoi l'aperçu ne s'est pas fait. `codeSortie` suit `sysexits.h`.
enum ErreurRenduPlugin: Error, Equatable {
    case usage(String)
    case lecture(chemin: String, raison: String)
    case manifeste(ErreurContrat)
    case reponse(ErreurContrat)
    case formeNonDeclaree(demandee: String, declarees: [String])
    case dessin
    case ecriture(chemin: String, raison: String)

    var codeSortie: Int32 {
        switch self {
        case .usage: 64
        case .lecture, .manifeste, .reponse, .formeNonDeclaree: 65
        case .dessin: 70
        case .ecriture: 73
        }
    }

    var phrase: String {
        switch self {
        case .usage(let m): m
        case .lecture(let c, let r): L("Impossible de lire « \(c) » : \(r).")
        case .manifeste(let e): L("Manifeste refusé : \(e.phrase) [\(e.code.rawValue)]")
        case .reponse(let e): L("Réponse refusée : \(e.phrase) [\(e.code.rawValue)]")
        case .formeNonDeclaree(let f, let d):
            L("Ce plugin ne déclare pas la forme « \(f) » ; il déclare : \(d.joined(separator: ", ")).")
        case .dessin: L("Le dessin n'a pas pu être produit.")
        case .ecriture(let c, let r): L("Impossible d'écrire « \(c) » : \(r).")
        }
    }
}

/// Les arguments du mode (purs, testés).
struct ArgumentsRenduPlugin: Equatable {
    var manifeste: String
    var reponse: String?
    var forme: Forme?
    var sombre = false
    var sortie: String
    /// Secondes depuis 1970. Absent : l'instant de la réponse (elle est donc fraîche, l'aperçu montre le plugin tel
    /// qu'il se montre quand il répond). Donné : on voit comment il se montre quand il se tait.
    var maintenant: Int?

    static let drapeau = "--render-plugin"

    /// `nil` = ce n'est pas ce mode (l'app démarre normalement). Une erreur = mode demandé, mal appelé.
    static func analyser(_ argv: [String]) -> Result<ArgumentsRenduPlugin, ErreurRenduPlugin>? {
        guard let i = argv.firstIndex(of: drapeau) else { return nil }
        var restants = Array(argv[(i + 1)...])
        func valeur(de nom: String) -> Result<String?, ErreurRenduPlugin> {
            guard let k = restants.firstIndex(of: nom) else { return .success(nil) }
            guard k + 1 < restants.count, !restants[k + 1].hasPrefix("--") else {
                return .failure(.usage(L("\(nom) attend une valeur.")))
            }
            let v = restants[k + 1]
            restants.removeSubrange(k...(k + 1))
            return .success(v)
        }
        guard let manifeste = restants.first, !manifeste.hasPrefix("--") else {
            return .failure(.usage(L("--render-plugin attend le chemin d'un plugin.json (\(RenduPlugin.protocole)).")))
        }
        restants.removeFirst()
        var a = ArgumentsRenduPlugin(manifeste: manifeste, sortie: "")
        do {
            a.reponse = try valeur(de: "--reponse").get()
            if let f = try valeur(de: "--forme").get() {
                guard let forme = Forme(rawValue: f) else {
                    return .failure(.usage(L("Forme inconnue « \(f) » (\(Forme.allCases.map(\.rawValue).joined(separator: ", "))).")))
                }
                a.forme = forme
            }
            if let t = try valeur(de: "--theme").get() {
                switch t {
                case "clair": a.sombre = false
                case "sombre": a.sombre = true
                default: return .failure(.usage(L("Thème inconnu « \(t) » (clair ou sombre).")))
                }
            }
            if let m = try valeur(de: "--maintenant").get() {
                guard let e = Int(m), e >= 0 else { return .failure(.usage(L("--maintenant attend un nombre de secondes."))) }
                a.maintenant = e
            }
            guard let sortie = try valeur(de: "--sortie").get(), !sortie.isEmpty else {
                return .failure(.usage(L("--sortie attend le chemin du PNG à écrire.")))
            }
            a.sortie = sortie
        } catch let e as ErreurRenduPlugin {
            return .failure(e)
        } catch {
            return .failure(.usage("\(error)"))
        }
        if let inconnu = restants.first { return .failure(.usage(L("Argument inconnu : \(inconnu)."))) }
        return .success(a)
    }
}

enum RenduPlugin {
    /// L'identifiant de CE mode. `dashboard-plugin render` le cherche DANS le binaire avant de le lancer : un Dashboard
    /// installé qui ignore `--render-plugin` ouvrirait toute l'application (fenêtre, moteur, réseau) au lieu de
    /// dessiner un PNG. Il vit dans la phrase d'usage (donc dans le binaire, jamais retiré comme inutilisé) ; le
    /// SDK en garde la même copie (`render.rs`) et un test compare les deux.
    static let protocole = "atelier-dashboard-render-plugin/1"

    /// Marge autour de la carte dans le PNG, en points.
    static let marge: CGFloat = 24
    /// Échelle du PNG (la carte est dessinée au canevas du mur, 960 x 540 pt).
    static let echelle: CGFloat = 2

    /// Ce que la carte montre : la réponse lue, avec l'instant demandé. Pur.
    static func presentation(manifeste: ManifestePlugin, reponse: ReponsePlugin?, maintenant: Int?) -> PresentationPlugin? {
        let instant = maintenant ?? reponse?.generatedAtEpoch ?? Int(Date().timeIntervalSince1970)
        let lecture = reponse.map { LecturePluginRecue(reponse: $0, terminee: true, echec: nil) } ?? .aucune
        return PresentationPlugin.calculer(manifeste: manifeste, approbation: .approuve, lecture: lecture,
                                           maintenant: Date(timeIntervalSince1970: TimeInterval(instant)))
    }

    /// Les boutons d'action que le mur montrerait : ceux que le filtre accorde au manifeste.
    static func actions(manifeste: ManifestePlugin, reponse: ReponsePlugin?) -> [ActionPluginAffichee] {
        guard let r = reponse else { return [] }
        let (accordees, _) = ModelePlugins.trierActions(r.actions, manifeste: manifeste, approbation: .approuve)
        return accordees.enumerated().map {
            ActionPluginAffichee(id: $0.offset, libelle: $0.element.0.libelleDuBouton(manifeste: manifeste), demandee: $0.element.0)
        }
    }

    /// Lit les deux fichiers, vérifie la forme, dessine. Aucune écriture, aucun processus.
    @MainActor
    static func png(_ a: ArgumentsRenduPlugin) -> Result<Data, ErreurRenduPlugin> {
        func lire(_ chemin: String) -> Result<Data, ErreurRenduPlugin> {
            do { return .success(try Data(contentsOf: URL(fileURLWithPath: chemin))) }
            catch { return .failure(.lecture(chemin: chemin, raison: error.localizedDescription)) }
        }
        let manifeste: ManifestePlugin
        switch lire(a.manifeste) {
        case .failure(let e): return .failure(e)
        case .success(let octets):
            do { manifeste = try ManifestePlugin.depuis(json: octets) } catch { return .failure(.manifeste(error)) }
        }
        var reponse: ReponsePlugin?
        if let chemin = a.reponse {
            switch lire(chemin) {
            case .failure(let e): return .failure(e)
            case .success(let octets):
                do { reponse = try ReponsePlugin.depuis(json: octets, manifeste: manifeste) } catch { return .failure(.reponse(error)) }
            }
        }
        let declarees = FormesPlugin.formes(manifeste)
        let forme = a.forme ?? declarees.first
        guard let forme, declarees.contains(forme) else {
            return .failure(.formeNonDeclaree(demandee: a.forme?.rawValue ?? "?", declarees: declarees.map(\.rawValue)))
        }
        guard let presentation = presentation(manifeste: manifeste, reponse: reponse, maintenant: a.maintenant) else {
            return .failure(.dessin)
        }
        Fonts.register()
        let p: Palette = a.sombre ? .night : .day
        let taille = forme.taille(grille: .mur)
        let carte = CartePluginVue(p: p, presentation: presentation, forme: forme,
                                   actions: actions(manifeste: manifeste, reponse: reponse))
        let planche = ZStack { p.bg; carte }
            .frame(width: taille.width + 2 * marge, height: taille.height + 2 * marge)
            .environment(\.colorScheme, a.sombre ? .dark : .light)
        let rendu = ImageRenderer(content: planche)
        rendu.scale = echelle
        guard let image = rendu.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return .failure(.dessin) }
        return .success(png)
    }

    /// Le point d'entrée du processus : `nil` = pas ce mode ; sinon le code de sortie, la phrase étant déjà sur
    /// stderr. Écrit le PNG seulement en cas de succès (aucun fichier à moitié fait).
    @MainActor
    static func siDemande(_ argv: [String]) -> Int32? {
        guard let analyse = ArgumentsRenduPlugin.analyser(argv) else { return nil }
        func dire(_ e: ErreurRenduPlugin) -> Int32 {
            FileHandle.standardError.write(Data((e.phrase + "\n").utf8))
            return e.codeSortie
        }
        switch analyse {
        case .failure(let e): return dire(e)
        case .success(let a):
            switch png(a) {
            case .failure(let e): return dire(e)
            case .success(let octets):
                do { try octets.write(to: URL(fileURLWithPath: a.sortie), options: .atomic) }
                catch { return dire(.ecriture(chemin: a.sortie, raison: error.localizedDescription)) }
                return 0
            }
        }
    }
}
