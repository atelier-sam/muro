import Foundation
import MonitorEngine

// MARK: - « Dupliquer pour modifier » (PLAN §1.10, D-R8)
//
// Un thème livré (l'Atelier) est un point de départ : on n'en retouche pas le fichier (il n'en a pas), on en COPIE un dans le
// dossier des thèmes, sous un nom libre, puis on le modifie dans l'éditeur qu'on veut. Cette copie est un thème de la personne
// comme un autre : même fiche, même version (qui repart de 1.0.0, c'est SA lignée), mêmes refus si elle ne passe plus la lecture.
//
// Pur et testé pour les noms ; l'écriture ne touche QUE le dossier des thèmes, et jamais un fichier existant.

enum DuplicationTheme {
    /// La version d'une copie : celle de la lignée de la personne, pas celle du thème copié.
    static let versionDeDepart = "1.0.0"

    /// « Atelier (copie) », puis « Atelier (copie 2)»… : le premier nom que ne porte aucun thème, majuscules et accents ignorés,
    /// et qui tient dans la borne d'un nom de thème.
    static func nom(depuis nom: String, pris: [String]) -> String {
        let occupes = Set(pris.map(replie))
        func candidat(_ n: Int) -> String {
            let suffixe = n == 1 ? L(" (copie)") : L(" (copie \(n))")
            let base = String(nom.prefix(ThemeJetons.borneNom - suffixe.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return base + suffixe
        }
        // POURQUOI borné : deux rangs différents finissent par deux suffixes différents, donc restent deux noms distincts après
        // `replie` ; au plus `occupes.count` noms sont pris, donc parmi `count + 1` candidats un est libre (tiroirs) : la borne
        // PROUVE la fin de la recherche (le repli, jamais atteint, évite seulement un crash), elle ne contourne pas `boucleSansFin`.
        return (1...(occupes.count + 1)).lazy.map(candidat).first { !occupes.contains(replie($0)) }
            ?? candidat(occupes.count + 1)
    }

    /// Le nom du fichier (sans « .theme.json ») : minuscules, sans accents, des tirets entre les mots, jamais rien de ce qu'un
    /// système de fichiers refuse ; « -2 », « -3 » tant qu'un fichier le porte déjà.
    static func identifiant(pour nom: String, pris: [String]) -> String {
        let plie = nom.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        var mots: [String] = []
        var courant = ""
        for c in plie.unicodeScalars {
            if c.isASCII, CharacterSet.alphanumerics.contains(c) { courant.unicodeScalars.append(c) }
            else if !courant.isEmpty { mots.append(courant); courant = "" }
        }
        if !courant.isEmpty { mots.append(courant) }
        // 48 caractères au plus (« -N » et « .theme.json » compris, très en deçà des 255 octets d'un nom de fichier), jamais
        // coupé sur un tiret : « atelier-atelier- », puis « atelier-atelier--2 ». Les mots ne sont jamais vides : il en reste un.
        var base = String((mots.isEmpty ? "theme" : mots.joined(separator: "-")).prefix(48))
        while base.hasSuffix("-") { base.removeLast() }
        let occupes = Set(pris.map { $0.lowercased() })
        if !occupes.contains(base) { return base }
        var n = 2
        while occupes.contains("\(base)-\(n)") { n += 1 }
        return "\(base)-\(n)"
    }

    private static func replie(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
    }
}

enum ErreurDuplicationTheme: Error, Equatable {
    /// Le nom ou la version ne passeraient pas la lecture (ne devrait pas arriver : les deux sont fabriqués ici).
    case refuse
    /// Le dossier n'a pas pu être créé ou le fichier écrit.
    case ecriture(String)

    var phrase: String {
        switch self {
        case .refuse: L("La copie ne passerait pas la lecture des thèmes : elle n'a pas été écrite.")
        case .ecriture(let detail): L("Le fichier de la copie n'a pas pu être écrit (\(detail)).")
        }
    }
}

extension SettingsStore {
    /// Copie `theme` dans le dossier des thèmes sous un nom libre, puis le met en service. Rend le nom du fichier, sans son suffixe.
    /// Rien n'est écrasé : un fichier qui existe déjà fait changer d'identifiant, jamais perdre son contenu.
    @discardableResult
    func dupliquerTheme(_ theme: ThemeJetons, fileManager: FileManager = .default) -> Result<String, ErreurDuplicationTheme> {
        rechargerThemes()
        let pris = themes.entrees.compactMap { $0.theme?.nom } + [ThemeJetons.atelier.nom]
        let nom = DuplicationTheme.nom(depuis: theme.nom, pris: pris)
        let id = DuplicationTheme.identifiant(pour: nom, pris: themes.entrees.map(\.id))
        guard let document = theme.documentDeCopie(nom: nom, version: DuplicationTheme.versionDeDepart) else { return .failure(.refuse) }
        do {
            try fileManager.createDirectory(at: dossierThemes, withIntermediateDirectories: true)
            try document.write(to: dossierThemes.appendingPathComponent(id + DossierThemes.suffixe), options: [.withoutOverwriting])
        } catch {
            return .failure(.ecriture(error.localizedDescription))
        }
        themeId = id
        return .success(id)
    }
}
