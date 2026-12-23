// Le don de Muro : le service commun des projets de l'éditeur, qui encaisse par Stripe.

import AtelierDashboard
import Foundation

extension ProduitDashboard: SoutienDuProduit {
    public static var soutien: SoutienProduit {
        SoutienProduit(service: URL(string: "https://vespry-donors.sam-muselet.workers.dev")!, projet: "muro")
    }
}
