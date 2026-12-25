import Foundation

// Le nettoyeur de sources PARTAGÉ par les gardes lexicales (`ChiffreAnimeGardeTests`, `GardeMouvementTests`).
//
// Extrait de `ChiffreAnimeGardeTests.code`, qui ne retirait que les lignes entièrement commentées et ce qui suit
// « ` //` » : un `//` dans une chaîne (`"http://…"`) coupait la ligne au mauvais endroit, un `/* … */` passait pour du
// code, et une chaîne qui CITE une API (`"withAnimation"`) faisait rougir la garde. Ici une petite machine à états lit
// le Swift comme le compilateur : commentaires de ligne, commentaires de bloc IMBRIQUÉS, chaînes simples, chaînes
// multilignes (`"""`), chaînes brutes (`#"…"#`) et interpolations (`"\(a ? "x" : "y")"`).
//
// Le résultat garde la MÊME suite de lignes que la source (un saut de ligne reste un saut de ligne) : un numéro de
// ligne trouvé dans le texte nettoyé est le numéro de ligne du fichier.
enum SourceNettoyee {

    /// La racine du dépôt (ou du worktree), depuis `#filePath` : aucun chemin de disque en dur (le disque a changé le
    /// 14/10, cf AGENTS.md).
    static var racine: URL {
        // Tests/AtelierDashboardTests/SourceNettoyee.swift → racine du dépôt.
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Tous les fichiers `.swift` sous `Sources/`, leur chemin relatif à la racine et leur contenu.
    static func sources() throws -> [(relatif: String, contenu: String)] {
        let dossier = racine.appendingPathComponent("Sources")
        guard let enumerateur = FileManager.default.enumerator(at: dossier, includingPropertiesForKeys: nil) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        var fichiers: [(relatif: String, contenu: String)] = []
        for cas in enumerateur {
            guard let url = cas as? URL, url.pathExtension == "swift" else { continue }
            let relatif = String(url.path.dropFirst(racine.path.count + 1))
            fichiers.append((relatif, try String(contentsOf: url, encoding: .utf8)))
        }
        return fichiers.sorted { $0.relatif < $1.relatif }
    }

    /// La source sans ses commentaires ni le CONTENU de ses chaînes : chaque caractère retiré devient une espace, les
    /// sauts de ligne restent. Les guillemets des chaînes restent (`""` se distingue de `"   "`). Avec
    /// `garderChaines`, le contenu des chaînes reste lui aussi (la règle « `Mouvement.sec` sans raison » lit la raison).
    static func nettoyer(_ source: String, garderChaines: Bool = false) -> String {
        var lecteur = Lecteur(Array(source), garderChaines: garderChaines)
        lecteur.lire()
        return String(lecteur.sortie)
    }

    /// Les lignes du texte nettoyé, rognées, sans les lignes vides : ce que lisait `ChiffreAnimeGardeTests.code`.
    static func code(_ source: String) -> [String] {
        nettoyer(source)
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: - La machine à états

    private struct Chaine {
        /// Nombre de `#` du délimiteur (chaîne brute) : `#"…"#` en a un, `"…"` aucun.
        let dieses: Int
        let multiligne: Bool
    }

    private enum Mode {
        case code
        case commentaireLigne
        case commentaireBloc(profondeur: Int)
        case chaine(Chaine)
    }

    private struct Lecteur {
        let c: [Character]
        let garderChaines: Bool
        var sortie: [Character] = []
        var i = 0
        var mode: Mode = .code
        /// Les interpolations ouvertes : la chaîne qui les contient et la profondeur de parenthèses dans l'expression.
        var interpolations: [(chaine: Chaine, profondeur: Int)] = []

        init(_ c: [Character], garderChaines: Bool) {
            self.c = c
            self.garderChaines = garderChaines
            sortie.reserveCapacity(c.count)
        }

        func suivant(_ decalage: Int = 1) -> Character? { i + decalage < c.count ? c[i + decalage] : nil }

        /// Y a-t-il `n` fois `ch` à partir de `depuis` ?
        func repete(_ ch: Character, _ n: Int, depuis: Int) -> Bool {
            guard depuis + n <= c.count else { return false }
            return (0..<n).allSatisfy { c[depuis + $0] == ch }
        }

        /// Émet `n` caractères source en les effaçant (sauts de ligne conservés), ou tels quels si `garder`. Un caractère
        /// effacé laisse AUTANT d'espaces qu'il avait d'unités UTF-16 (un émoji en prend deux) : le texte nettoyé et celui
        /// qui garde les chaînes ont la même longueur, les positions de l'un valent pour l'autre.
        mutating func emettre(_ n: Int, garder: Bool = false) {
            for _ in 0..<n {
                guard i < c.count else { return }
                let ch = c[i]
                if garder || ch.isNewline { sortie.append(ch) } else { sortie.append(contentsOf: repeatElement(" ", count: ch.utf16.count)) }
                i += 1
            }
        }

        mutating func lire() {
            while i < c.count {
                switch mode {
                case .code: lireCode()
                case .commentaireLigne:
                    if c[i].isNewline { sortie.append(c[i]); i += 1; mode = .code } else { emettre(1) }
                case .commentaireBloc(let profondeur): lireBloc(profondeur)
                case .chaine(let chaine): lireChaine(chaine)
                }
            }
        }

        /// Où se ferme l'expression régulière `#/…/#` qui s'ouvre ici, sur la même ligne.
        func finDExpression() -> Int? {
            var k = i + 2
            while k + 1 < c.count, !c[k].isNewline {
                if c[k] == "/", c[k + 1] == "#" { return k }
                k += 1
            }
            return nil
        }

        mutating func lireCode() {
            let ch = c[i]
            let dansInterpolation = !interpolations.isEmpty
            // Dans une interpolation, l'expression fait partie de la chaîne : effacée comme elle.
            let garder = !dansInterpolation || garderChaines

            // Une expression régulière `#/…/#` : ses accolades et ses guillemets ne sont pas du code. Son contenu s'efface.
            if ch == "#", suivant() == "/", let fin = finDExpression() {
                emettre(2, garder: garder)
                emettre(fin - i)
                emettre(2, garder: garder)
                return
            }
            if ch == "/", suivant() == "/" { mode = .commentaireLigne; emettre(2); return }
            if ch == "/", suivant() == "*" { mode = .commentaireBloc(profondeur: 1); emettre(2); return }

            if let ouverture = ouvertureDeChaine() {
                // Le délimiteur d'ouverture reste (guillemets et `#`) ; seul le contenu est effacé.
                emettre(ouverture.longueur, garder: !dansInterpolation || garderChaines)
                mode = .chaine(ouverture.chaine)
                return
            }

            if dansInterpolation {
                if ch == "(" { interpolations[interpolations.count - 1].profondeur += 1 }
                if ch == ")" {
                    interpolations[interpolations.count - 1].profondeur -= 1
                    if interpolations[interpolations.count - 1].profondeur == 0 {
                        let rendue = interpolations.removeLast().chaine
                        emettre(1, garder: garderChaines)
                        mode = .chaine(rendue)
                        return
                    }
                }
            }
            emettre(1, garder: garder)
        }

        /// Si une chaîne s'ouvre ici : le délimiteur (`"`, `"""`, `#"`, `#"""`…) et sa longueur.
        func ouvertureDeChaine() -> (chaine: Chaine, longueur: Int)? {
            var j = i
            while j < c.count, c[j] == "#" { j += 1 }
            guard j < c.count, c[j] == "\"" else { return nil }
            let dieses = j - i
            let multiligne = repete("\"", 3, depuis: j)
            return (Chaine(dieses: dieses, multiligne: multiligne), dieses + (multiligne ? 3 : 1))
        }

        mutating func lireBloc(_ profondeur: Int) {
            if c[i] == "/", suivant() == "*" {
                mode = .commentaireBloc(profondeur: profondeur + 1); emettre(2)
            } else if c[i] == "*", suivant() == "/" {
                mode = profondeur == 1 ? .code : .commentaireBloc(profondeur: profondeur - 1); emettre(2)
            } else {
                emettre(1)
            }
        }

        mutating func lireChaine(_ chaine: Chaine) {
            let ch = c[i]
            // Fermeture : le guillemet (ou les trois) puis autant de `#` que le délimiteur d'ouverture.
            let guillemets = chaine.multiligne ? 3 : 1
            if ch == "\"", repete("\"", guillemets, depuis: i), repete("#", chaine.dieses, depuis: i + guillemets) {
                // Les guillemets d'une chaîne de plus haut niveau restent ; ceux d'une chaîne imbriquée dans une
                // interpolation sont effacés avec l'expression qui les contient.
                emettre(guillemets + chaine.dieses, garder: interpolations.isEmpty || garderChaines)
                mode = .code
                return
            }
            // Échappement : `\` suivi des `#` du délimiteur, puis `(` ouvre une interpolation, autre chose s'ignore.
            if ch == "\\", repete("#", chaine.dieses, depuis: i + 1) {
                let apres = i + 1 + chaine.dieses
                if apres < c.count, c[apres] == "(" {
                    emettre(2 + chaine.dieses, garder: garderChaines)
                    interpolations.append((chaine, 1))
                    mode = .code
                } else {
                    emettre(min(2 + chaine.dieses, c.count - i), garder: garderChaines)
                }
                return
            }
            // Une chaîne simple ne passe pas à la ligne : une fin de ligne la ferme (source invalide, on ne se perd pas).
            if ch.isNewline, !chaine.multiligne { sortie.append(ch); i += 1; mode = .code; return }
            emettre(1, garder: garderChaines)
        }
    }
}
