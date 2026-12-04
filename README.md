# TagSync

TagSync est une app Mac pour parcourir ta bibliothèque Rekordbox, écouter tes morceaux,
les taguer et préparer tes sets. Tout ce que tu changes est écrit dans Rekordbox
(My Tags, label, playlists), avec une sauvegarde de ta bibliothèque avant chaque écriture.

Une app iPhone existe aussi (en option) pour taguer depuis ton téléphone.

---

## Ce qu'il te faut

- Un Mac avec une puce Apple (M1 ou plus récent)
- **macOS 26** ou plus récent
- **Rekordbox 6 ou 7**, ouvert au moins une fois sur ce Mac (pour que ta bibliothèque existe)

Rien d'autre à installer : pas de Python, pas de Terminal.

---

## Installer

1. Télécharge le fichier `TagSync-1.0.dmg` et ouvre-le.
2. Glisse **TagSync** sur le dossier **Applications**.
3. Éjecte le DMG, puis ouvre TagSync depuis **Applications**
   (pas depuis le DMG ni Téléchargements : l'app te le dira sinon).

### « TagSync ne peut pas être ouvert » la première fois

TagSync n'est pas distribué par l'App Store, donc macOS le bloque au premier lancement.
C'est normal, et il ne le fera qu'une fois :

1. Clique **OK** (ou **Terminé**) sur le message.
2. Ouvre **Réglages Système › Confidentialité et sécurité**.
3. Tout en bas, à côté de « TagSync a été bloqué », clique **Ouvrir quand même**.
4. Confirme avec ton mot de passe (ou Touch ID), puis **Ouvrir**.

---

## Premier lancement

TagSync lit ta bibliothèque Rekordbox tout seul : le premier chargement peut prendre
quelques secondes.

- Si macOS demande que **python3** contrôle **Musique**, tu peux accepter
  (TagSync garde alors l'app Musique à jour quand tu renommes un morceau) ou refuser :
  l'app marche sans.
- Ouvre les réglages avec **⌘,** pour la suite.

### Réglages

- **Tags** : chaque section de tags de TagSync est reliée à une catégorie My Tag de ton
  Rekordbox. Choisis-les une fois au début. Tu peux renommer, ajouter ou fusionner des tags.
- **Labels** : ta liste de labels, proposée quand tu choisis le label d'un morceau.
  Le bouton « Ajouter les labels de ma bibliothèque » la remplit à partir de Rekordbox.
- **Apparence** : thème de l'app.
- **iPhone** : le code pour connecter l'app iPhone (voir plus bas).

---

## Au quotidien

- **Parcourir** : Morceaux, Ajouts récents, Hors playlists, tes playlists Rekordbox,
  tes artistes, albums, genres et labels. La barre de filtres combine tags, BPM et
  tonalités compatibles avec le morceau en cours.
- **Écouter** : double-clique un morceau. La forme d'onde en bas permet de te déplacer.
- **Taguer** : sélectionne un ou plusieurs morceaux et ouvre le panneau **Infos**.
- **Préparer un set** : « Nouveau set » dans la barre latérale, puis glisse des morceaux
  dedans. Tes sets apparaissent dans Rekordbox, dans le dossier « TagSync ».

### Quand c'est écrit dans Rekordbox ?

Rekordbox ne supporte pas qu'on modifie sa bibliothèque pendant qu'il tourne. Donc :

- **Rekordbox fermé** : tes changements sont écrits au bout de quelques secondes.
- **Rekordbox ouvert** : ils attendent, et sont écrits dès que tu le quittes.

L'icône TagSync dans la barre des menus montre ce qui est en attente.
Avant chaque écriture, TagSync fait une copie de ta bibliothèque (les 10 dernières sont gardées).

---

## App iPhone (en option)

L'app iPhone n'est pas sur l'App Store : elle s'installe depuis Xcode, il faut me demander.

Pour la connecter :

1. Le Mac et l'iPhone sont sur le **même Wi-Fi**, et TagSync est installé sur le Mac.
2. Sur le Mac : **TagSync › Réglages › iPhone**, copie le code.
3. Sur l'iPhone : onglet **Sync**, colle le code dans **Token**. C'est à faire une seule fois.

L'iPhone trouve le Mac tout seul sur le réseau, pas besoin d'adresse IP.

---

## Questions fréquentes

**Il manque des morceaux.**
Seuls les morceaux qui sont des fichiers sur ton Mac apparaissent. Les morceaux en
streaming dans Rekordbox (SoundCloud, Beatport, Tidal…) ne sont pas affichés.

**Il faut utiliser l'app Musique (iTunes) ?**
Non. TagSync lit Rekordbox. Si tu as l'app Musique, TagSync la garde à jour, sinon il s'en passe.
L'app iPhone, elle, a besoin de tes morceaux dans Musique.

**« Rekordbox introuvable ».**
Ouvre Rekordbox une fois pour qu'il crée ta bibliothèque, puis clique « Réessayer ».

**« Pont TagSync injoignable ».**
Quitte et rouvre TagSync. Si ça continue, envoie-moi le fichier
`~/Library/Logs/TagSync/bridge.log` (dans le Finder : **Aller › Aller au dossier…**, colle le chemin).

**Où sont mes données TagSync ?**
Dans `~/Library/Application Support/TagSync/data` : réglages, historique et
sauvegardes de ta bibliothèque Rekordbox (`backups/`).

**Mettre à jour TagSync.**
Comme pour l'installation : glisse la nouvelle version dans Applications et remplace l'ancienne.
Tes réglages sont gardés.

**Désinstaller.**
Mets TagSync à la corbeille. Pour tout enlever, supprime aussi
`~/Library/Application Support/TagSync`, `~/Library/Logs/TagSync` et
`~/Library/LaunchAgents/com.tagsync.bridge.plist`.

---

Pour les développeurs : voir [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
