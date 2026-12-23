/// Quelle disposition le grand bloc musique de l'Ambient prend : les paroles (pochette et identité à gauche, paroles à
/// droite) ou le lecteur (grande pochette). PUR : `MusicBlock` ne fait que l'appliquer, les tests le rejouent.
///
/// Pourquoi une règle à part : au changement de morceau, les paroles de l'ancien s'effacent et celles du nouveau arrivent
/// du réseau une seconde plus tard. Décider sur la seule présence des paroles faisait passer l'écran au lecteur PUIS le
/// ramener aux paroles, deux changements de disposition en une seconde (24/11 : « ça saute »).
enum DispositionAmbient: Equatable {
    case paroles
    case lecteur

    /// - Parameters:
    ///   - demandees: la bascule paroles de l'utilisateur.
    ///   - presentes: des paroles sont chargées pour le morceau courant.
    ///   - enAttente: la recherche des paroles du nouveau morceau est en vol ET l'ancien en avait (`AppModel.parolesEnAttente`,
    ///     bornée dans le temps par le modèle).
    static func choisir(demandees: Bool, presentes: Bool, enAttente: Bool) -> DispositionAmbient {
        demandees && (presentes || enAttente) ? .paroles : .lecteur
    }
}
