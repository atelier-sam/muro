import AppKit
import Foundation

/// Mode « banc » : une instance de TEST lancée par `Scripts/banc-cpu.sh` (`open -n App.app --args --banc-sans-moteur`).
///
/// Pourquoi (23/11) : le banc lançait une SECONDE app, identique à celle du mur, qui démarrait son moteur
/// de surveillance (alertes Telegram en double pendant un incident), prenait la dalle Wokyis en kiosque (l'app
/// du mur se retrouvait cachée) et gardait l'écran allumé. Une mesure de processeur n'a besoin de rien de cela :
/// seulement du rendu et de ses données d'affichage (lecteur, météo, agenda...).
///
/// Ce que le mode COUPE, et seulement cela (un fichier par décision, la garde `GardeCpuMurTests` les compte) :
///  - le moteur de surveillance, le magasin d'état de la pastille, la synchro de cookies ;
///  - le drapeau d'ouverture du gestionnaire de secrets écrit par l'extension Chrome, le raccourci global ⌥⌘P ;
///  - la boucle de relance du rendu (`GardeRendu`), qui relance une app dont le texte est vide ;
///  - le maintien de l'écran allumé ;
///  - le KIOSQUE : la fenêtre s'ouvre en fenêtre normale sur l'écran principal, jamais sur la dalle murale.
///
/// L'invariant du Dashboard reste vrai ici comme ailleurs : il n'écrit JAMAIS `state.json`.
enum ModeBanc {
    /// L'argument de lancement. Un argument plutôt qu'une variable d'environnement : `open` ne transmet pas
    /// l'environnement de son appelant à l'app lancée, alors que `--args` arrive tel quel.
    /// Plus long que 15 octets à dessein : une chaîne Swift plus courte vit dans les registres, pas dans le
    /// binaire, et `Scripts/banc-cpu.sh` ne pourrait plus vérifier (`strings`) qu'une app construite connaît le mode.
    static let argument = "--banc-sans-moteur"

    /// Pur : le mode est-il demandé par ces arguments ? (testé)
    static func demande(par arguments: [String]) -> Bool { arguments.contains(argument) }

    /// Décidé UNE fois, au lancement du processus : le mode ne change pas en cours de route.
    static let actif: Bool = demande(par: CommandLine.arguments)

    /// Construit pour le développement (`swift build` sans `-c release`). Un produit VENDU garde son essai et sa licence en mode
    /// banc : il les lit sans les écrire, et la carte de fin arrête le mur comme d'habitude. L'argument est dans le binaire
    /// publié : sans rien de lisible, seule une version de développement ouvre donc le mur (`ModeleLicence`).
    static let developpement: Bool = {
        #if DEBUG
        true
        #else
        false
        #endif
    }()

    /// Pur : l'écran sur lequel poser la fenêtre d'un banc. Jamais la dalle murale (`EcranMural`), même si elle
    /// est la seule à porter le cadre enregistré de la fenêtre ; `nil` quand elle est le SEUL écran (le banc
    /// laisse alors la fenêtre où le système l'a mise : rien à déplacer sans autre écran).
    static func ecranDuBanc(parmi ecrans: [(nom: String, taille: CGSize)]) -> Int? {
        let mural = EcranMural.choisir(ecrans)
        return ecrans.indices.first { $0 != mural }
    }

    /// Dépose la fenêtre du banc sur un écran qui n'est pas la dalle murale, à la taille du canevas de design
    /// (960 x 540), en haut à gauche de la zone visible. Rien à faire hors mode banc.
    @MainActor static func poser(_ fenetre: NSWindow) {
        guard actif else { return }
        let ecrans = NSScreen.screens
        guard let i = ecranDuBanc(parmi: ecrans.map { ($0.localizedName, $0.frame.size) }) else { return }
        let zone = ecrans[i].visibleFrame
        let taille = CGSize(width: min(960, zone.width), height: min(540, zone.height))
        let cadre = CGRect(x: zone.minX + 24, y: zone.maxY - taille.height - 24, width: taille.width, height: taille.height)
        if fenetre.screen !== ecrans[i] || fenetre.frame.size != cadre.size {
            Fenetres.poser(fenetre, cadre: cadre)
        }
    }
}
