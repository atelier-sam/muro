// IdentiteDuProduit.swift
//
// LE fichier du nom de l'app publique : Muro (nom choisi le 17/12/2026). Le changer, c'est changer les valeurs ci-dessous
// (et `EditeurPublic.swift`, d'où elles viennent), et rien d'autre : `Scripts/dev-build.sh` les lit dans le binaire
// construit (`--identite-produit`) pour nommer le paquet, son identifiant et son icône ; le cœur les lit pour ses dossiers,
// ses journaux, son trousseau. (Le nom du BINAIRE SwiftPM, `Muro`, est celui du produit de `Package.swift`, le même que
// `nomCourt` : le paquet reprend `nomCourt`.)
//
// Ce que ce produit n'écrit JAMAIS : le dossier d'état du produit privé (celui de son moteur), le dossier de réglages et
// de mur de ce produit privé dans `~/Library/Application Support`, ses préférences ni son trousseau. Ses fichiers sont
// sous `~/Library/Application Support/<nomCourt>/`, ses préférences sous son propre identifiant de paquet.

import Foundation
import MonitorEngine

extension ProduitMoteur: IdentiteDuProduit {
    public static var identiteDuProduit: IdentiteProduit {
        // L'identifiant du paquet est celui d'un domaine que l'éditeur possède (`EditeurPublic`), jamais l'identifiant du
        // produit privé : les deux produits ne partagent ni préférences ni trousseau.
        .standard(nomCourt: "Muro", nomAffiche: "Muro", identifiantPaquet: EditeurPublic.identifiantPaquet,
                  agentHTTP: EditeurPublic.agentHTTP,
                  icone: "Sources/MuroApp/AppIcon.icns")
    }
}

extension ProduitMoteur: CatalogueDuProduit {
    public static var adresseDuCatalogue: String? { EditeurPublic.adresseCatalogue }
}
