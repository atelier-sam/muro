// RapportProbleme.swift
//
// Ce qui part avec le message d'un problème. L'écran montre les MÊMES lignes que celles du texte envoyé : rien n'est ajouté
// à l'envoi. Ni nom, ni adresse, ni rendez-vous : un plugin n'est nommé que s'il vient de la bibliothèque publique.

import AppKit
import Foundation
import IOKit
import MonitorEngine

struct PluginDuRapport: Equatable, Sendable {
    let nom: String
    let version: String
}

struct ContexteProbleme: Equatable, Sendable {
    var version: String
    var langue: String
    var mac: String
    var macos: String
    /// La taille du mur en pixels ; nil = aucun écran.
    var ecran: CGSize?
    var plugins: [PluginDuRapport] = []
    /// Les plugins de la personne : comptés, jamais nommés.
    var autres = 0
    var pannes: [PanneCarte] = []

    /// Les lignes « nom : valeur », celles de l'écran et du texte.
    func lignes(produit: String) -> [(nom: String, valeur: String)] {
        [
            (produit, L("\(version), \(langue)")),
            ("Mac", L("\(mac), macOS \(macos)")),
            (L("Écran"), ecran.map { "\(Int($0.width)) × \(Int($0.height))" } ?? L("inconnu")),
            (L("Plugins"), textePlugins),
            (L("En panne"), textePannes),
        ]
    }

    private var textePlugins: String {
        var parties = plugins.map { "\($0.nom) \($0.version)" }
        if autres > 0 { parties.append(parties.isEmpty ? L("\(autres) à toi") : L("et \(autres) à toi")) }
        return parties.isEmpty ? L("aucun") : parties.joined(separator: ", ")
    }

    private var textePannes: String {
        guard !pannes.isEmpty else { return L("aucune") }
        return pannes.map { L("\(TitresWidgets.titre(.natif($0.carte))) : \($0.motif.phrase)") }.joined(separator: " ; ")
    }

    /// Le corps de l'e-mail et ce que « Copier » met au presse-papiers. Jamais de saut de ligne en tête : Mail y ajoute « > ».
    func texte(message: String, produit: String) -> String {
        let saisi = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let suite = lignes(produit: produit).map { L("\($0.nom) : \($0.valeur)") }
        return ([saisi.isEmpty ? L("(rien écrit)") : saisi, "", L("Ce qui part avec ton message")] + suite)
            .joined(separator: "\n")
    }

    /// Un plugin dont la provenance est prouvée (`ProvenancePlugin`) est public : lui seul est nommé. Un plugin de la bibliothèque publique est nommé par le nom de son manifeste, jamais par celui qu'on a donné à un
    /// exemplaire.
    static func plugins(_ groupes: [[EntreePlugin]])
        -> (publics: [PluginDuRapport], autres: Int) {
        var publics: [PluginDuRapport] = []
        var autres = 0
        for groupe in groupes {
            guard let premier = groupe.first else { continue }
            if premier.provenance.publication != nil, let manifeste = premier.manifeste {
                publics.append(PluginDuRapport(nom: premier.nom, version: manifeste.version))
            } else {
                autres += 1
            }
        }
        return (publics, autres)
    }

    /// « Mac mini » + « M4 » : le nom commercial sans son année, et la puce quand elle est d'Apple.
    static func nomDuMac(produit: String?, puce: String?, modele: String) -> String {
        guard let produit, !produit.isEmpty else { return modele }
        let nom = produit.components(separatedBy: " (")[0]
        guard let puce, puce.hasPrefix("Apple ") else { return nom }
        return "\(nom) \(puce.dropFirst("Apple ".count))"
    }

    static func versionMacOS(_ v: OperatingSystemVersion) -> String {
        "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }

    // MARK: Ce Mac

    @MainActor static func lire(groupes: [[EntreePlugin]]) -> ContexteProbleme {
        let p = plugins(groupes)
        // L'écran où le mur est posé, pas celui qu'une règle lui donnerait.
        let mur = FenetreMurale.fenetre?.screen ?? NSScreen.main
        return ContexteProbleme(
            version: MisesAJour.version,
            langue: Traduction.langue == .francais ? L("en français") : L("en anglais"),
            mac: nomDuMac(produit: nomProduit(), puce: sysctlTexte("machdep.cpu.brand_string"),
                          modele: sysctlTexte("hw.model") ?? "Mac"),
            macos: versionMacOS(ProcessInfo.processInfo.operatingSystemVersion),
            ecran: mur.map { CGSize(width: $0.frame.width * $0.backingScaleFactor,
                                    height: $0.frame.height * $0.backingScaleFactor) },
            plugins: p.publics, autres: p.autres, pannes: PannesDuMur.partage.liste)
    }

    private static func sysctlTexte(_ nom: String) -> String? {
        var taille = 0
        guard sysctlbyname(nom, nil, &taille, nil, 0) == 0, taille > 1 else { return nil }
        var octets = [CChar](repeating: 0, count: taille)
        guard sysctlbyname(nom, &octets, &taille, nil, 0) == 0 else { return nil }
        return String(decoding: octets.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    /// Le nom commercial (« Mac mini (2024) ») que le Mac porte dans son arbre de périphériques (puces Apple).
    private static func nomProduit() -> String? {
        let entree = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entree != 0 else { return nil }
        defer { IOObjectRelease(entree) }
        let valeur = IORegistryEntryCreateCFProperty(entree, "product-name" as CFString, kCFAllocatorDefault, 0)
        guard let data = valeur?.takeRetainedValue() as? Data else { return nil }
        return String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
    }
}
