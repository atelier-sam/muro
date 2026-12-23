// RoutageTuile.swift
//
// Où mène le toucher d'une tuile du mur : une CARTE par-dessus le mur (le cas général, `DetailOverlay`), ou une PAGE du
// carrousel. Règle PURE, testée (`RoutageTuileTests`).
//
// Pourquoi la musique mène à une page, demande du 28/11 : « quand je clique sur le widget… ça ouvre le widget de lecture en
// cours sur le Mac, pas le widget de la musique Spotify, qui est beaucoup plus détaillé ». La carte `MusicDetail`
// (« Lecture ») est une mise en page à part, plus pauvre (ni paroles ni volume) et trop large pour sa carte (coupée à
// gauche au mur). La vue détaillée de la musique, c'est la page plein cadre (`AmbientScene` : pochette, paroles, file,
// volume, toutes les commandes de la source). Toucher la tuile y glisse, comme le décidait le lot M2
// (`decision-musique.md` §1) ; la tuile elle-même ne change pas.

enum RoutageTuile {

    enum Destination: Equatable {
        /// La carte du widget, par-dessus le mur.
        case carte
        /// Une page du carrousel, atteinte par le même chemin qu'un raccourci (`.pageDuMurDemandee`).
        case page(DashPage)
    }

    static func destination(_ kind: WidgetKind) -> Destination {
        switch kind {
        case .spotify: .page(.ambient)
        default: .carte
        }
    }
}
