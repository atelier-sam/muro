// OuvreurRaccourci.swift
//
// Exécute un raccourci. Trois règles :
//  - NSWorkspace SEULEMENT : `openApplication(at:configuration:)` pour une application, `open(_:)` pour une
//    adresse. Jamais un shell, jamais `open -a` : un libellé ou une adresse bizarre reste une donnée ;
//  - une application désinstallée ne s'ouvre pas, elle le DIT (« Le gestionnaire de secrets n'est plus installé ») ;
//  - un échec se rend en phrase, jamais avalé (la tuile la montre 8 s, comme le bouton du gestionnaire de secrets).
//
// La décision (`decider`) est pure : elle se teste sans ouvrir quoi que ce soit.

import AppKit
import MonitorEngine

/// Ce qu'il faut faire d'un raccourci touché.
enum GesteRaccourci: Equatable {
    case ouvrirApplication(URL)
    case ouvrirAdresse(URL)
    /// Une page ou une carte du Dashboard : c'est le mur qui la porte, pas ce fichier.
    case page(PageInterne)
    /// Rien à ouvrir ; la phrase dit pourquoi.
    case refuse(String)
}

/// `package` (le type et `systeme`) depuis P2d : c'est la valeur par défaut d'un initialiseur de `RangeeRaccourcis` que la
/// page Agents (module privé des sessions) appelle, et une valeur par défaut ne peut nommer que ce que l'appelant voit.
@MainActor
public struct OuvreurRaccourci {
    /// Où est l'application (nil = absente).
    var urlApplication: (String) -> URL? = { ApplicationsInstallees.partage.url($0) }
    var ouvrirApplication: (URL, @escaping @Sendable (Error?) -> Void) -> Void = { url, fin in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, erreur in fin(erreur) }
    }
    var ouvrirAdresse: (URL) -> Bool = { NSWorkspace.shared.open($0) }

    public static let systeme = OuvreurRaccourci()

    static func phraseAbsente(_ r: Raccourci) -> String { L("\(r.libelle) n'est plus installé.") }

    func decider(_ r: Raccourci) -> GesteRaccourci {
        switch r.action {
        case .app(let id):
            guard let url = urlApplication(id) else { return .refuse(Self.phraseAbsente(r)) }
            return .ouvrirApplication(url)
        case .adresse(let url):
            return .ouvrirAdresse(url)
        case .page(let page):
            return .page(page)
        }
    }

    /// Ouvre une application ou une adresse. Une page n'est PAS ouverte ici (`.page` rend `false` :
    /// l'appelant la confie au mur). `siEchec` reçoit la phrase à dire, sur le fil principal.
    /// `package` : une unité d'un autre module ouvre son application par ce même chemin.
    @discardableResult
    public func ouvrir(_ r: Raccourci, siEchec: @escaping @MainActor (String) -> Void) -> Bool {
        switch decider(r) {
        case .ouvrirApplication(let url):
            let libelle = r.libelle
            ouvrirApplication(url) { erreur in
                guard let erreur else { return }
                let phrase = L("\(libelle) ne s'est pas ouvert : \(erreur.localizedDescription)")
                Task { @MainActor in siEchec(phrase) }
            }
            return true
        case .ouvrirAdresse(let url):
            if !ouvrirAdresse(url) { siEchec(L("Aucune application ne sait ouvrir \(url.absoluteString).")) }
            return true
        case .page:
            return false
        case .refuse(let phrase):
            siEchec(phrase)
            return true
        }
    }
}
