// EditeurPublic.swift
//
// La LISTE D'ÉDITEUR du produit public : les seules chaînes ENTIÈRES où le nom de l'éditeur (celui de son domaine) a le droit
// d'apparaître dans le binaire Muro. Toute autre occurrence de ce nom y est une fuite.
//
// Une seule source, lue par trois gardes sans qu'aucune ne recopie la liste :
//  - `Scripts/garde-binaire-public.sh` : chaque ligne de `strings` du binaire est comparée à ces chaînes par ÉGALITÉ (jamais
//    un préfixe ni un motif : `…/muro-interne` ou `fr.atelier-sam.muro.interne` restent des fuites), et une chaîne qui n'est
//    plus dans le binaire rougit aussi (la liste ne ment jamais) ;
//  - la garde des sources (`ReleveFuites`) : ces littéraux, et seulement eux, ne comptent pas dans CE fichier ;
//  - `EditeurPublicTests` : la clé de format des thèmes est celle du cœur.
//
// Pourquoi un fichier Swift de la cible, et pas un texte à côté : le binaire est compilé de CE fichier, une valeur ne peut
// donc pas dériver de la liste (`identiteDuProduit` lit ces constantes, il ne les recopie pas). Les gardes lisent les lignes
// `static let nom = "valeur"` : une chaîne ajoutée à la liste s'écrit donc dans ce même format, une par ligne.

enum EditeurPublic {
    /// L'identifiant du paquet : sous-système des journaux, service du trousseau, domaine des préférences.
    static let identifiantPaquet = "fr.atelier-sam.muro"
    /// L'agent HTTP présenté aux services tiers qui demandent un contact (LRCLIB) : la page du projet.
    static let agentHTTP = "Muro (+https://code.atelier-sam.fr/projets/muro)"
    /// L'index signé de la bibliothèque de plugins. Un futur index d'une AUTRE forme prendra une autre adresse : les apps d'avant
    /// continueraient de recevoir les retraits par celle-ci.
    static let adresseCatalogue = "https://muro.atelier-sam.fr/plugins/index.json"
    /// Le nom et l'adresse que MET Norway demande à chaque app, pour prévenir au lieu de couper (accord du 24/12). Rien d'autre
    /// ne part avec la requête.
    static let agentMeteo = "muro.atelier-sam.fr contact+muro@atelier-sam.fr"
    /// La clé des réglages propres au Dashboard dans un thème (`$extensions`), un identifiant de FORMAT partagé avec
    /// `plugin-sdk` : la renommer casserait les thèmes existants sans rien gagner. Elle vient du cœur
    /// (`ThemeJetons.extensionCle`), `EditeurPublicTests` vérifie que les deux sont identiques.
    static let cleFormatThemes = "fr.atelier-sam.dashboard"
    /// Le service qui encaisse et signe les licences.
    static let serviceLicence = "https://licence.muro.atelier-sam.fr"
    /// Où écrire : la licence, un problème.
    static let contact = "mailto:contact+muro@atelier-sam.fr"
    /// Les trois liens de Réglages › Aide.
    static let questions = "https://github.com/atelier-sam/muro/discussions/categories/q-a"
    static let idees = "https://github.com/atelier-sam/muro/discussions/categories/ideas"
    static let guidePlugins = "https://github.com/atelier-sam/muro/blob/main/docs/plugins.md"
}
