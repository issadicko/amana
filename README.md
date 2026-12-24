<img src="docs/icon.png" width="112" alt="Icône d'Amana">

# Amana

Amana est un gestionnaire d'accès pour macOS, avec une extension Chrome. Il garde tes mots de passe, tes serveurs, tes bases de données, tes clés d'API et tes notes dans un fichier chiffré.

Site : [amana.dickode.net](https://amana.dickode.net)

L'app n'appelle jamais le réseau. L'extension parle seulement à l'app de ton Mac.

<img src="docs/app.jpg" width="760" alt="Fenêtre d'Amana avec des accès fictifs">

## Installer l'app

Il faut macOS 14 ou plus récent, sur puce Apple ou Intel.

1. Télécharge [Amana.zip](https://github.com/issadicko/amana/releases/latest/download/Amana.zip), ouvre-le et glisse Amana dans Applications.
2. Ouvre Amana. macOS la bloque, car l'app n'a pas été validée par Apple.
3. Va dans Réglages Système > Confidentialité et sécurité, puis clique sur « Ouvrir quand même ».

Pour construire l'app toi-même, il faut Xcode :

```bash
git clone https://github.com/issadicko/amana.git && cd amana
```

```bash
./Scripts/build-app.sh
```

```bash
cp -R "dist/Amana.app" /Applications/
```

Au premier lancement, choisis un mot de passe maître. L'app affiche ensuite un code de secours, une seule fois. Range ce code hors du Mac : sans lui et sans mot de passe maître, personne ne peut rouvrir le coffre.

## Installer l'extension

<img src="docs/extension.png" width="300" alt="Menu de l'extension sur un site d'essai">

1. Dans l'app, ouvre Réglages > Navigateurs et active Google Chrome.
2. Clique sur « Afficher le dossier ».
3. Dans Chrome, ouvre `chrome://extensions` et active « Mode développeur ».
4. Glisse le dossier « Extension » sur cette page.
5. Ouvre l'extension avec ⌘⇧L. L'app te demande d'autoriser ce navigateur.

Après une mise à jour de l'app, clique sur le bouton de rechargement de l'extension dans `chrome://extensions`.

Brave, Edge, Chromium et Vivaldi apparaissent aussi dans les réglages. Seul Chrome for Testing a été essayé.

## Utiliser

| Touches | Action |
| --- | --- |
| ⌃⌥P | Ouvrir la recherche rapide, depuis n'importe quelle app |
| ↩ | Copier le mot de passe |
| ⇧↩ | Copier l'identifiant |
| ⌥↩ | Copier le code à usage unique |
| ⌘↩ | Ouvrir l'accès dans l'app |
| ⌘N | Créer un accès |
| ⌘L | Verrouiller |
| ⌘⇧L | Ouvrir l'extension, dans Chrome |

- **Se connecter.** Clique dans le champ : Amana affiche tes comptes du site juste en dessous. Un clic remplit le formulaire. Au clavier, utilise ↓ puis ↩. Le bouton vert ouvre le menu complet.
- **Remplir sans clic.** Dans un accès, active « Remplir dès l'ouverture du site ». Amana remplit alors le formulaire toute seule, mais ne l'envoie jamais.
- **Créer un compte ou changer de mot de passe.** Clique dans le champ du nouveau mot de passe : Amana en propose un, solide, et remplit aussi la confirmation. Elle respecte la longueur maximale du champ.
- **Partager un compte entre sous-domaines.** Avec un compte d'entreprise (Active Directory), le même mot de passe ouvre `rh.exemple.com` et `mail.exemple.com`. À la connexion sur le deuxième site, Amana propose de l'ajouter au premier accès, ou de couvrir tout `exemple.com`. « Compte séparé » garde un mot de passe propre à ce site. Pour des doublons existants, ouvre l'un d'eux et clique sur « Regrouper ».
- **Retrouver un mot de passe généré.** S'il n'a pas été enregistré, il attend dans « Générés ». Amana garde les 30 derniers.
- **Enregistrer un compte.** Connecte-toi normalement. L'app propose d'enregistrer le mot de passe dans une fenêtre en haut à droite de l'écran.
- **Reprendre tes mots de passe.** Réglages > Données importe le CSV exporté par Chrome, Firefox, Safari, Bitwarden ou 1Password.
- **Repérer un faux site.** Si tu tapes un mot de passe du coffre sur un autre domaine, Amana affiche les deux adresses et retient le premier envoi du formulaire. « Je connais ce site » arrête l'alerte pour cette adresse.
- **Corriger.** « À corriger » liste les mots de passe faibles, réutilisés, vieux de plus d'un an, et les accès expirés.
- **Se connecter en SSH.** `ssh` et `git` utilisent les clés privées du coffre, après ton accord. Voir [L'agent SSH](#lagent-ssh).
- **Suivre.** Le journal garde les 500 derniers événements : quel secret, à quelle heure, par quelle app.

## L'agent SSH

Quand tu tapes `git push` ou `ssh prod`, Amana affiche une demande avec la clé, l'app et la commande. Si tu acceptes, elle signe la connexion. La clé privée ne quitte pas l'app.

1. Crée un accès « Serveur ». Choisis ta clé dans `~/.ssh`, ou clique sur « Créer une clé ».
2. Pour une clé créée dans Amana, copie la clé publique depuis la fiche et ajoute-la au serveur ou à GitHub.
3. Dans Réglages > SSH, active l'agent et clique sur « Relier ».
4. Teste ta connexion. Quand elle marche, tu peux retirer la copie de la clé qui reste dans `~/.ssh`. Garde d'abord une sauvegarde du coffre.

Remplis le champ « Hôte » (`github.com`, par exemple) : Amana propose cette clé en premier. Beaucoup de serveurs coupent la connexion après six clés refusées.

- **« Jusqu'au verrouillage »** accepte les demandes suivantes de la même app pour la même clé.
- **Si le coffre est fermé**, la fenêtre s'ouvre et `ssh` attend une minute. Si tu la fermes sans déverrouiller, l'agent ne redemande rien pendant deux minutes.
- **Si Amana est fermée**, `ssh` utilise tes clés habituelles.
- **Pour signer tes commits**, ajoute à `~/.zshrc` la ligne `SSH_AUTH_SOCK` copiée depuis Réglages > SSH.

Les clés Ed25519, ECDSA et RSA marchent. Amana ne lit pas encore les clés protégées par une phrase secrète. Elle ne marche pas avec les serveurs qui exigent une signature RSA avec SHA-1.

## Sécurité

### Le coffre

Une clé aléatoire de 256 bits chiffre les données avec AES-GCM. Trois moyens d'accès ouvrent chacun leur propre copie chiffrée de cette clé :

- **Le mot de passe maître**, ralenti par 600 000 tours de PBKDF2-SHA512. L'algorithme Argon2id résiste mieux aux cartes graphiques, mais macOS ne le fournit pas. J'ai préféré PBKDF2 à une dépendance externe.
- **Le code de secours**, qui vaut 160 bits de hasard.
- **Touch ID**, si tu l'actives. La Secure Enclave garde la clé et exige ton empreinte à chaque ouverture.

Le coffre se verrouille après 10 minutes sans activité, à la mise en veille et au verrouillage de la session.

### L'extension

Chrome lance un petit relais, `AmanaHost`, qui transmet chaque demande à l'app par un socket local. L'app contrôle quatre points :

1. Le programme connecté est bien son propre relais. Elle compare l'empreinte de son code.
2. Tu as autorisé le navigateur qui a lancé ce relais. Elle le reconnaît à sa signature.
3. L'adresse de la page correspond à l'accès. `example.com` couvre `login.example.com`, mais pas `example.com.pirate.net`. Un accès https ne se remplit jamais sur une page http.
4. Le coffre est ouvert.

L'extension reçoit un seul mot de passe à la fois, et seulement après ton clic, sauf pour les accès où tu as activé le remplissage automatique. Elle n'en stocke aucun.

Le menu affiché sous les champs vit dans la page, donc une page piégée pourrait essayer de le cacher pour voler un clic. Amana demande à Chrome si le menu est réellement visible. Elle ignore le clic si le menu est couvert, transparent, déformé ou affiché depuis moins de 0,4 seconde. La page ne peut pas lire le contenu du menu.

Ce menu a un coût : si un pirate prend le contrôle de Chrome sur un site, il peut demander tes mots de passe de ce site-là, sans ton clic. Pour revenir au seul menu de l'extension, désactive « Proposer comptes et mots de passe sous les champs » dans Réglages > Navigateurs.

Le remplissage automatique est désactivé par défaut, car un site piraté lirait le mot de passe sans attendre ton clic. Quand tu l'actives, Amana exige l'adresse exacte de l'accès, une page en https ou locale, un formulaire visible et vide dans la page principale, et un seul compte candidat. Ce réglage est propre à chaque accès : couper les propositions sous les champs ne le désactive pas.

### L'alerte de faux site

L'extension envoie à l'app chaque mot de passe que tu tapes, après une pause de 0,25 seconde. L'app le compare au coffre et ne le garde pas. L'alerte s'affiche dans une fenêtre de l'app, que la page ne peut pas cacher.

L'alerte réduit le risque sans le supprimer. Une fausse page peut lire chaque touche avant l'envoi : après une alerte, change le mot de passe si le site est faux. L'alerte ne marche pas quand le coffre est verrouillé, ni sur un faux champ qui n'est pas un vrai champ de mot de passe.

### L'agent SSH

L'agent est désactivé par défaut. Il écoute sur un socket que seul ton compte peut ouvrir, et il ne signe que deux choses : une connexion SSH ou un contenu au format de `ssh-keygen -Y`. Il refuse le reste.

La fenêtre d'accord ne prend pas le clavier, donc une touche tapée dans le terminal ne peut pas accepter à ta place. Si la demande vient d'un serveur distant (`ssh -A`), elle affiche un avertissement et « Jusqu'au verrouillage » disparaît.

La commande affichée aide à reconnaître la demande, mais un programme malveillant peut la falsifier. Si tu n'as rien lancé, refuse.

### Ce qu'Amana ne protège pas

- Un logiciel malveillant qui tourne avec ton compte peut lire l'écran et le clavier. Aucun gestionnaire de mots de passe ne résiste à ce cas.
- Swift ne garantit pas l'effacement immédiat des secrets en mémoire après le verrouillage.
- Changer le mot de passe maître ne change pas les anciennes sauvegardes. Elles s'ouvrent encore avec l'ancien.
- Aucun expert externe n'a audité ce code.

## Fichiers

| Chemin | Contenu |
| --- | --- |
| `~/Library/Application Support/Amana/coffre.amana` | Le coffre chiffré |
| `~/Library/Application Support/Amana/Sauvegardes` | Une copie par jour d'utilisation, les dix dernières |
| `~/Library/Application Support/Amana/agent.sock` | Le socket de l'agent SSH, présent quand il est actif |
| `~/Library/Application Support/Amana/Extension` | L'extension à charger dans Chrome |

## Développer

```bash
swift test
```

Pour essayer l'app sans toucher à ton coffre, crée un coffre fictif dans un autre dossier :

```bash
AMANA_DATA_DIR=/tmp/amana swift run AmanaDemo
```

```bash
open --env AMANA_DATA_DIR=/tmp/amana "dist/Amana.app"
```

| Dossier | Contenu |
| --- | --- |
| `Sources/AmanaCore` | Chiffrement, stockage, règles de site, réponses à l'extension |
| `Sources/Amana` | L'interface et le serveur local |
| `Sources/AmanaHost` | Le relais lancé par Chrome |
| `Sources/AmanaDemo` | Le générateur de coffre fictif |
| `extension` | L'extension Chrome, sans étape de construction |
| `docs` | Le site, publié par GitHub Pages |

Le projet n'utilise aucune dépendance externe.

## Licence

Amana est distribué sous licence [MIT](LICENSE).
