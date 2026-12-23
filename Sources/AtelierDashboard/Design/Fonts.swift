import SwiftUI
import CoreText

// Enregistre la police embarquée (Inter, celle d'Echo) au lancement.
// Si l'enregistrement échoue, Typo retombe sur la sans système.
//
// POURQUOI LE DISQUE INTERNE (12/10 : « à beaucoup de moments, affiche n'importe quoi »).
// L'accesseur `Bundle.module` de SwiftPM cherche son bundle à la RACINE de l'app
// (`AtelierDashboard.app/AtelierDashboard_AtelierDashboard.bundle`), où `dev-build.sh` ne le met pas
// (il est dans `Contents/Resources`). Il retombait donc sur le dossier de build, sur le disque
// externe Crucial, et l'app installée lisait sa police LÀ. Or Crucial refuse par moments toute
// lecture tout en restant monté (12/10 : 08:55 et 14:12). La police enregistrée par URL perd alors
// son fichier : chaque texte à redessiner sort VIDE, sa place restant réservée (les métriques sont
// déjà en mémoire). Écran du 12/10 16:21 : heure, titre, paroles et capsules vides, données justes
// dans l'arbre d'accessibilité ; une instance saine mappait `/Volumes/Crucial/…/Inter.ttf`, la
// cassée ne le mappait plus ; relancer a tout rendu. Même motif que le « tout est déconnecté » du
// 28/09. Et si Crucial n'est pas monté au lancement, `Bundle.module` fait `fatalError`.
// D'où : enregistrer par URL le fichier de `Contents/Resources`, sur le disque INTERNE, comme
// l'app installée l'a toujours embarqué. Pas depuis la mémoire : mesuré le 12/10,
// `CTFontManagerRegisterGraphicsFont` perd les graisses de la police variable (tout en Regular),
// et `CTFontManagerRegisterFontDescriptors` sur des octets ne la rend pas trouvable par son nom.
enum Fonts {
    // Écrit au lancement (App.init) et par la garde de rendu, toujours sur le fil principal ;
    // lu ensuite par Typo.
    nonisolated(unsafe) private(set) static var registered = false
    /// Fichiers enregistrés, gardés pour pouvoir les réenregistrer.
    nonisolated(unsafe) private(set) static var fichiers: [URL] = []

    /// Les fichiers embarqués : Inter (la police d'Echo, celle de l'Atelier) et les deux familles que les thèmes peuvent
    /// choisir en plus, Poppins et Playfair Display. Une famille que `ThemeJetons.polices` autorise DOIT avoir ici ses
    /// fichiers (un test le garde) : un thème ne charge jamais une police, il choisit parmi celles-ci.
    static let noms = ["Inter", "Inter-Italic",
                       "Poppins-Regular", "Poppins-Medium", "Poppins-SemiBold", "Poppins-Bold",
                       "PlayfairDisplay", "PlayfairDisplay-Italic"]
    /// Le nom du MODULE qui porte les ressources, lu du compilateur (`AtelierDashboard.Fonts` → `AtelierDashboard`) : il ne
    /// peut pas dériver de la cible qu'il décrit.
    static let nomModule: String = String(reflecting: Fonts.self).split(separator: ".").first.map(String.init) ?? "AtelierDashboard"
    /// SwiftPM nomme le bundle de ressources `<Paquet>_<Cible>.bundle`. On ne devine que la fin, `_<Cible>.bundle` : le nom du
    /// PAQUET change (le produit public vit dans le paquet de Muro, un renommage du paquet), pas celui de la cible, et un
    /// littéral entier retomberait sur `Bundle.module`, qui s'arrête net (`fatalError`) dans une `.app`.
    static var suffixeBundle: String { "_\(nomModule).bundle" }

    /// Le bundle de ressources de la cible dans un dossier `Resources` (celui d'une `.app`), quel que soit le nom du paquet.
    static func urlBundle(dans ressources: URL) -> URL? {
        let contenu = (try? FileManager.default.contentsOfDirectory(at: ressources, includingPropertiesForKeys: nil)) ?? []
        return contenu.filter { $0.lastPathComponent.hasSuffix(suffixeBundle) }
            .min { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func register() {
        guard !registered else { return }
        guard let bundle = bundleRessources() else { return }
        let urls = noms.compactMap { n in
            bundle.url(forResource: n, withExtension: "ttf", subdirectory: "Fonts")
                ?? bundle.url(forResource: n, withExtension: "ttf")
        }
        guard !urls.isEmpty else { return }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
        fichiers = urls
        registered = true
    }

    /// Désenregistre puis réenregistre les mêmes fichiers : CoreText les rouvre (nouvelle
    /// projection en mémoire). Utilisé par `GardeRendu` quand le texte témoin ne se dessine plus.
    static func reenregistrer() {
        guard !fichiers.isEmpty else { register(); return }
        CTFontManagerUnregisterFontURLs(fichiers as CFArray, .process, nil)
        CTFontManagerRegisterFontURLs(fichiers as CFArray, .process, true, nil)
    }

    /// Où lire les polices. App installée : `Contents/Resources/<bundle>`, sur le disque INTERNE.
    /// Hors app (`swift run`, tests) : `Bundle.module`. Jamais `Bundle.module` depuis une `.app` :
    /// son repli est le dossier de build sur Crucial, et il fait `fatalError` si celui-ci manque.
    static func bundleRessources(principal: Bundle = .main) -> Bundle? {
        if let dossier = principal.resourceURL, let res = urlBundle(dans: dossier), let b = Bundle(url: res) {
            return b
        }
        guard principal.bundleURL.pathExtension != "app" else { return nil }
        return Bundle.module
    }
}
