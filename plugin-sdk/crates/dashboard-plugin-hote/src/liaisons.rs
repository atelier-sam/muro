//! Les liaisons générées depuis `plugin-sdk/wit/dashboard-plugin.wit`, la SEULE description du contrat. Rien d'écrit à la
//! main ici : le reste du crate convertit ces types vers les siens (`rendu`), pour que le protocole et les essais ne
//! dépendent pas de la forme exacte du code généré.
//!
//! Tous les imports sont `trappable` : une lecture peut ARRÊTER le rendu (annulation, échéance totale, application partie)
//! au lieu de rendre une valeur au plugin.

wasmtime::component::bindgen!({
    path: "../../wit/dashboard-plugin.wit",
    world: "plugin",
    imports: { default: trappable },
});
