# Business model pour Timelapse

## Contexte

Timelapse transforme des années de photos en montage vidéo de visage aligné (« regarde comme il/elle a grandi »). Atouts structurels à exploiter :

- **100 % on-device** (Vision + EdgeFace CoreML local) → coût marginal par utilisateur ≈ 0, pas de serveurs, pas de comptes.
- **Privacy by design** : les visages ne quittent jamais l'appareil — argument marketing fort face aux apps cloud, et compatible avec la cible la plus sensible (photos d'enfants).
- **Charge émotionnelle élevée** : le produit fini (montage d'un enfant qui grandit) est un objet de partage/cadeau — propice au bouche-à-oreille et à des achats « occasion » (anniversaire, fête des mères).
- **Cible cœur** : parents (0–12 ans de l'enfant), puis propriétaires d'animaux, projets personnels (selfie quotidien type Noah Kalina).

Comparables marché : 1 Second Everyday (abonnement ~36 €/an), Tinybeans/FamilyAlbum (abonnement famille), AgeLapse (gratuit/open-source, UX datée = pas une vraie menace), apps « baby book » avec impression.

---

## Proposition 1 — Freemium + déblocage à vie (one-time unlock) ⭐ recommandée pour le lancement

**Principe** : l'app est gratuite et pleinement fonctionnelle pour *essayer* ; un achat unique débloque tout.

| | Gratuit | Premium (achat unique ~12,99 €) |
|---|---|---|
| Photos sources par TimeFace | 20 max | Illimité |
| Personnes (TimeFaces) | 1 | Illimité |
| Export | 720p avec watermark discret | 4K MP4 + GIF sans watermark |
| Réglages | Vitesse de base | Ordre, cadrage, vitesse avancés |

- **Pourquoi ça colle** : coût marginal nul → pas besoin de revenu récurrent pour survivre ; le moment de conversion est naturel (l'utilisateur a *vu* son montage en preview, il veut l'export propre) ; positionnement « pas d'abonnement, pas de cloud, vos photos restent chez vous » = différenciateur.
- **Risques** : plafond de revenu (pas de LTV récurrente) ; mono-achat = pression sur le volume de téléchargements.
- **Revenu indicatif** : 10 000 DL/mois × 4 % conversion × 12,99 € × 0,85 (App Store Small Business) ≈ 4 400 €/mois.

## Proposition 2 — Abonnement « mémoires vivantes »

**Principe** : transformer le montage ponctuel en rituel récurrent pour justifier un abonnement (~14,99 €/an ou 1,99 €/mois).

Valeur récurrente à construire :
- **Montage auto-actualisé** : chaque mois, l'app détecte les nouvelles photos de la personne et régénère le montage (« +3 photos ce mois-ci »).
- Rappels « photo du mois », widget écran d'accueil avec le visage du mois vs il y a un an.
- Multi-personnes, sync iCloud des TimeFaces, montages thématiques (anniversaire automatique).

- **Pour** : LTV élevée, revenu prévisible, le cas d'usage « enfant qui grandit » dure des années — le churn naturel est faible tant que l'enfant grandit.
- **Contre** : fatigue de l'abonnement (surtout face au pitch privacy/simplicité) ; exige de développer les features récurrentes *avant* de pouvoir le vendre honnêtement.

## Proposition 3 — Hybride à étages (freemium → unlock → abonnement optionnel)

**Principe** : combiner 1 et 2 dans une échelle de prix, à la manière des meilleures apps indés (ex. Halide, Flighty).

1. **Gratuit** : 1 TimeFace, 20 photos, export 720p watermarké.
2. **Unlock à vie 19,99 €** : tout le moteur de montage, exports 4K illimités.
3. **Abonnement « Suivi » 9,99 €/an** (optionnel, au-dessus de l'unlock) : montages auto-actualisés, widgets, rappels, sync iCloud.

- **Pour** : capte les deux profils (allergiques à l'abonnement *et* utilisateurs long-terme) ; l'abonnement ne verrouille que la valeur réellement récurrente — éthique et lisible.
- **Contre** : paywall plus complexe à expliquer ; à réserver pour une v2 quand les features récurrentes existent.

## Proposition 4 — Gratuit + produits physiques (print-on-demand)

**Principe** : l'app numérique est gratuite (ou freemium léger) ; la monétisation vient d'objets imprimés à forte charge émotionnelle :

- **Flipbook de croissance** (le montage en petit livret à feuilleter) ~24,99 €
- Poster grille chronologique des visages, cadres, livre photo annuel
- Via API print-on-demand (Gelato, Peecho) — pas de stock ni logistique propre.

- **Pour** : panier moyen élevé, marges 30–50 %, produit-cadeau parfait (grands-parents !), zéro concurrence directe sur le flipbook de visage aligné.
- **Contre** : complexité opérationnelle (SAV, qualité d'impression, retours), revenu saisonnier (Noël, fêtes), nécessite du volume d'utilisateurs.

## Proposition 5 — Licence B2B du pipeline

**Principe** : le vrai actif est le pipeline détection → reconnaissance → alignement → encodage, entièrement on-device. Le licencier en SDK à :

- **Photographes scolaires** (portrait année après année → montage offert/vendu aux parents — marché très structuré en France),
- apps de baby-book / suivi de grossesse,
- crèches et écoles privées (produit de fin d'année).

- **Pour** : contrats à 4–5 chiffres, peu de clients à gérer, valorise la techno plutôt que le volume.
- **Contre** : effort commercial, support, packaging SDK — c'est un *deuxième métier* ; à n'envisager que si le B2C prouve la qualité du pipeline.

---

## Recommandation

**Lancer avec la Proposition 1** (freemium + unlock à vie ~12,99 €, StoreKit 2, paywall au moment de l'export), en gardant la **Proposition 3 comme trajectoire v2** une fois les features récurrentes construites (montage auto-actualisé, widgets), et la **Proposition 4 (flipbook)** comme test de panier élevé dès que la base utilisateurs le permet.

Raisons : c'est le modèle le plus aligné avec la structure de coûts (zéro marginal), le positionnement privacy (« pas de compte, pas d'abonnement »), et le moment émotionnel de conversion (la preview du montage de son enfant est le meilleur paywall possible). Il est aussi le plus simple à implémenter : un seul produit StoreKit, un gating sur 4 points du code existant.

### Implications d'implémentation

- **StoreKit 2** : un produit non-consommable `com.timelapseapp.Timelapse.lifetime` ; service `Services/PurchaseService.swift` (@Observable, `Transaction.currentEntitlements`).
- **Gating** : limite de photos dans `SourcePhotoPickerView` (`PHPickerConfiguration.selectionLimit`), limite de TimeFaces à la création (`TimeFaceEditorView`), watermark + plafond 720p dans `MontageExporter` (le plafonnement GIF 600 px existe déjà comme modèle), réglages avancés dans `MontageSettingsView`.
- **Paywall** : sheet SwiftUI au moment de l'export (et bouton « Débloquer » discret dans les réglages), thème sombre/orange existant.
- Pas de serveur, pas d'analytics tierces invasives (cohérent avec le pitch privacy) — App Store Connect suffit au départ.

### Vérification (si implémentation)

- Tests unitaires du gating (limites photos/TimeFaces, watermark présent en gratuit, absent en premium) avec un `PurchaseService` injectable.
- Test manuel en sandbox StoreKit (fichier `.storekit` de configuration dans le scheme) : achat, restauration, suppression/réinstallation.
