<p align="center"><img src="Sources/MuroApp/AppIcon.svg" width="96" alt=""></p>
<h1 align="center">Muro</h1>
<p align="center">Un tableau de bord pour le petit écran à côté de ton Mac.<br>La musique et ses paroles, la météo, tes rendez-vous.</p>
<p align="center"><a href="https://github.com/atelier-sam/muro/releases/latest"><b>Télécharger pour Mac</b></a> &nbsp;·&nbsp; <a href="https://muro.atelier-sam.fr/fr/">Le site</a> &nbsp;·&nbsp; <a href="docs/plugins.md">Écrire un plugin</a> &nbsp;·&nbsp; <a href="README.md">English</a></p>

<a href="https://muro.atelier-sam.fr/fr/"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/banner-night-fr.webp"><img src="docs/images/banner-day-fr.webp" width="100%" alt="Un tableau de bord pour le petit écran à côté de ton Mac. Un petit ordinateur beige sur un bureau, son écran montre la chanson en cours et ses paroles."></picture></a>

<p align="center">
  <img src="docs/images/card-music-fr.webp" width="49%" alt="La musique prend tout l'écran : la pochette donne ses couleurs, les paroles suivent la chanson.">
  <img src="docs/images/card-day-fr.webp" width="49%" alt="Ta journée en un coup d'œil : la pluie qui arrive et tes rendez-vous, lus dans Calendrier.">
  <img src="docs/images/card-outage-fr.webp" width="49%" alt="Un site tombe, tu le vois : il prend la grande place, avec l'erreur, jusqu'à son retour.">
  <img src="docs/images/card-home-fr.webp" width="49%" alt="La maison à portée de main : lampes et prises Home Assistant. Le plugin se construit encore soi-même.">
  <img src="docs/images/card-screens-fr.webp" width="49%" alt="Tous les écrans, remplis : large ou en hauteur, le mur prend la forme de l'écran.">
  <a href="docs/plugins.md"><img src="docs/images/card-plugins-fr.webp" width="49%" alt="Ta carte, en quelques lignes : n'importe quel programme répond un petit JSON, Muro le dessine."></a>
</p>

Muro est écrit en SwiftUI. Il a été dessiné pour un écran de 5 pouces en 1280 × 720, regardé de près, et prend la forme des écrans plus larges ou en hauteur. Il tourne sur ton Mac : pas de compte, pas de publicité, pas de mesure d'audience.

Cette version se télécharge et marche sans payer. Si elle te sert, tu peux m'offrir un café.

<p><a href="https://muro.atelier-sam.fr/fr/#cafe"><img src="docs/images/coffee-fr.webp" height="40" alt="Offrir un café"></a></p>

## Ce qu'il montre

- **Musique** : ce qui joue sur ce Mac, avec la pochette, les commandes, et les paroles qui défilent quand elles existent. Elle passe en plein écran quand rien d'autre ne presse. Avec l'app Spotify du Mac, tu as aussi le volume, sans compte à brancher.
- **Rendez-vous** : ceux de l'app Calendrier, ou d'une adresse iCal privée. Lecture seule.
- **Météo** : par [MET Norway](https://www.met.no/en), sans compte.
- **Services** : des vérifications HTTP et TCP depuis ton Mac, avec des notifications sur le Mac ou par Telegram.
- **Maison** : les appareils qu'un plugin expose. Celui de Home Assistant n'est pas encore dans la bibliothèque : tu le construis à partir de l'[exemple](plugin-sdk/exemples/home-assistant).
- **Tes plugins** : un script, un fichier, une adresse web ou un module WebAssembly isolé.

Tu ranges les cartes directement sur le mur. Quand quelque chose tombe en panne, sa carte prend la grande case jusqu'à ce que ce soit réglé.

L'application suit la langue du Mac : le français si c'est ta première langue, l'anglais sinon.

## Installer

Il faut un Mac à puce Apple et macOS 14 ou plus récent.

1. Télécharge `Muro-x.y.z.zip` depuis la [dernière version](../../releases/latest) et décompresse-la.
2. Glisse Muro dans Applications et ouvre-le.
3. Déplace sa fenêtre sur ton petit écran et passe-la en plein écran. Muro y retourne tout seul la fois suivante ; l'écran se choisit aussi dans **Réglages › Général**.

L'application est signée et validée par Apple. Elle propose de chercher les mises à jour une fois par jour ; ça se change dans **Réglages › Avancé**.

## Construire

Il faut Swift 6.3, Rust et CMake.

```sh
swift build -c release --product Muro
Scripts/dev-build.sh   # fabrique build/Muro.app
```

L'application construite ainsi a une signature provisoire : macOS peut redemander ses autorisations après chaque construction.

## Surveiller tes services

Crée `services.yaml` dans `~/Library/Application Support/Muro/` :

```yaml
poll_interval_seconds: 30
services:
  - id: blog
    name: Blog
    type: http
    url: https://example.com/
    ok_codes: [200, 301]
    timeout_seconds: 10
    monitored_by: [mac]
  - id: nas
    name: NAS
    type: tcp
    host: 192.0.2.10
    port: 445
    monitored_by: [mac]
```

Un service sans `monitored_by: [mac]` est ignoré.

## Écrire un plugin

Un plugin est un dossier avec un fichier `plugin.json`. Il donne des données, Muro les dessine. Un plugin ne choisit pas sa place sur le mur, et rien ne tourne avant que tu aies lu ce qu'il fera et donné ton accord. Si ses fichiers changent, il est suspendu jusqu'à un nouvel accord.

Un plugin `exec` tourne avec tes droits, sans bac à sable. Un plugin `wasm` tourne dans une boîte et ne lit que les sites qu'il déclare : préfère-le pour un plugin que tu partages.

```sh
alias muro-plugin="/Applications/Muro.app/Contents/Helpers/muro-plugin"
muro-plugin init ~/mes-plugins/horloge --modele python
muro-plugin run ~/mes-plugins/horloge
muro-plugin install ~/mes-plugins/horloge
```

L'outil est livré avec Muro. Un agent peut aussi s'en servir : `claude mcp add muro -- /Applications/Muro.app/Contents/Helpers/muro-plugin mcp`.

Le contrat complet est dans [docs/plugins.md](docs/plugins.md), les exemples dans [plugin-sdk/exemples](plugin-sdk/exemples).

## Vie privée

Les jetons sont dans le trousseau de macOS. Il n'y a aucun suivi. Voici tout ce que l'application contacte :

- **Les paroles, seulement si tu dis oui :** à chaque nouveau morceau, le titre et l'artiste partent chez [LRCLIB](https://lrclib.net), avec l'album et la durée quand une première recherche ne trouve rien de bon. Pour un morceau Spotify, son identifiant sert aussi à chercher les paroles dans la [base AMLL](https://github.com/amll-dev/amll-ttml-db), sur GitHub. Tu peux changer d'avis dans Réglages › Plugins › Musique.
- **Les pochettes :** avec l'app Spotify, la pochette du morceau en cours est téléchargée sur les serveurs de Spotify.
- **La météo :** [MET Norway](https://www.met.no/en) reçoit la position de ta ville, au kilomètre près. Son nom se cherche sur ton Mac, dans une liste de [GeoNames](https://www.geonames.org/).
- **Les plugins :** une fois par jour, la liste des plugins, sur `muro.atelier-sam.fr`. C'est aussi elle qui arrête un plugin devenu dangereux. Rien sur toi ne part.
- **Les mises à jour :** GitHub, une fois par jour, si tu l'acceptes.
- **Les services :** ceux de ta liste. Pour distinguer une panne de service d'une coupure de réseau, l'application vérifie aussi que `1.1.1.1` répond ; cette adresse se change dans `services.yaml`.
- **Ce que tu branches :** ton adresse iCal, Telegram, et les sites que tes plugins déclarent.

## Participer

Voir [CONTRIBUTING.md](CONTRIBUTING.md) et [les règles de discussion](CODE_OF_CONDUCT.md). Pour signaler une faille, voir [SECURITY.md](SECURITY.md).

## Licence

L'app est sous [Elastic License 2.0](LICENSE) : tu peux lire, modifier, compiler et partager le code, mais pas retirer ni contourner la clé de licence, ni proposer Muro comme service hébergé. Les outils de plugins (`plugin-sdk/`, `docs/`) sont sous [Apache License 2.0](plugin-sdk/LICENSE) : tes plugins sont à toi.

Voir [NOTICE](NOTICE) pour les polices et les composants d'autres auteurs.
