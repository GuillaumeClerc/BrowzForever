# Browz Forever

Addon de la guilde **Browz Forever** (WoW Forever, Horde).

## Installer l'addon

**Avec l'appli CurseForge** (le plus simple, mises à jour automatiques) : ouvre
**https://www.curseforge.com/wow/addons/browz-forever-addon** et clique sur **Install** (le projet est « non
répertorié » : il ne sort pas dans la recherche, seul ce lien y mène).

**À la main** : télécharge le zip sur cette page, et mets le dossier `BrowzForever` dans
`World of Warcraft\_forever_\Interface\AddOns\`.

Puis lance le jeu et tape `/browz` (ou clique sur l'icône de banque près de la minimap, ou sur la macro « Browz BDG »).

L'addon ne fait rien en dehors de la guilde Browz Forever.
Pour le donner à un nouveau membre : onglet **Liaison → Lien de l'addon** (ou `/browz lien`), puis Ctrl+C. Lien du client pont : `/browz client`.

### Ce que fait l'addon

- **Banque** : vue de la banque de guilde comme dans le jeu (onglets) ou en liste, consultable partout.
- **Liaison** : tes métiers, tes personnages, ton pseudo Discord (Browzer te demandera de confirmer en message privé).
- **Talents** et **équipement** : visibles sur le Discord de la guilde (`/browz inspect`).
- **Demandes** : demande des objets de la banque avec une explication ; les officiers acceptent, l'addon retire les objets et prépare le courrier.
- **Banque (coffre)** : bouton **Ranger** à côté de la recherche du coffre (types d'onglet, fusion des piles, tri par familles).
- **Craft** : qui sait fabriquer quoi dans la guilde, par métier puis par catégorie (Explosifs, Pièces…) ou en cherchant le nom d'un objet, avec les composants déjà en banque ; et les **commandes de craft**, dans une fenêtre dédiée (aussi sur Discord : `/browz commande`).

## Pour tous ceux qui veulent aider : le pont

Un addon WoW ne peut pas accéder à internet. Un « pont » (le PC d'un membre qui fait tourner le client) fait le lien
avec Discord : sans pont connecté, le Discord ne se met plus à jour (en jeu, l'addon continue de marcher entre
membres connectés). **Plus il y a de ponts, mieux ça vit** : n'importe quel membre peut en être un, officier ou pas.

1. Sur le Discord de la guilde, tape `/browz cle` : Browzer te donne ta **clé personnelle** (garde-la pour toi).
2. Télécharge **BrowzClient.exe** et **Installer.bat** (page *Releases* du dépôt), mets-les dans le même dossier et
   lance **Installer.bat** : le client s'installe et se lancera tout seul à chaque démarrage du PC, sans fenêtre.
3. Au premier lancement, une petite fenêtre demande l'adresse du bot (donnée avec la clé, sinon demande-la à
   Bellock) et ta clé. Pour les changer plus tard : raccourci **« Browz Forever - reglages »** sur le bureau (la
   fenêtre revient aussi toute seule si le bot refuse ta clé).
4. En jeu : rien à faire, le pont s'active tout seul quand le client tourne sur le PC (`/browz pont off` pour le couper).

Les officiers voient les clés et leur dernière utilisation (`/browz cles`) et peuvent en retirer une (`/browz revoquer`).

Le client **se met à jour tout seul** (il vérifie les *Releases* du dépôt au démarrage puis toutes les 6 h).
Pour le redémarrer (et vérifier tout de suite s'il y a une mise à jour), relance simplement `BrowzClient.exe`.
`Desinstaller.bat` l'arrête et le retire du démarrage ; `Voir le journal.bat` ouvre son journal.
Windows peut afficher un avertissement (« Windows a protégé votre ordinateur ») : c'est normal pour un petit
programme non signé, clique sur *Informations complémentaires → Exécuter quand même*.

> Ne publie jamais ton `config.json` (déjà exclu par `.gitignore`).

## Licence

© 2026 Guillaume Clerc (Bellock). Tous droits réservés : usage personnel autorisé, redistribution et réutilisation du code interdites sans accord. Détails dans [LICENSE](LICENSE).

La base des recettes de l'onglet Craft vient de [LibProfessionDB](https://www.curseforge.com/wow/addons/libprofessiondb) (Pimptasty, licence MIT, voir `addon/BrowzForever/LICENCE_ProfessionDB.txt`) : elle est intégrée, rien à installer en plus.
