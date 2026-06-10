//
//  MontageFlowUITests.swift
//  TimelapseUITests
//
//  Reproduit le flux complet : créer une personne → ajouter des références →
//  choisir des photos sources → générer. Captures d'écran à chaque étape
//  (extraites du .xcresult pour diagnostic).
//
//  Pré-requis : photothèque du simulateur peuplée (xcrun simctl addmedia).
//  Lancer avec -parallel-testing-enabled NO (clones sans photothèque).
//

import XCTest

final class MontageFlowUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor
    func testGenerateMontageFlow() throws {
        let app = XCUIApplication()
        app.launch()

        snap(app, "01-launch")

        // --- Onglet Personnes : créer "Test" si absente
        app.tabBars.buttons["Personnes"].tap()
        if !app.staticTexts["Test"].waitForExistence(timeout: 2) {
            app.navigationBars.buttons["Ajouter"].tap()
            let nameField = app.textFields.firstMatch
            XCTAssertTrue(nameField.waitForExistence(timeout: 5), "champ nom absent")
            nameField.tap()
            nameField.typeText("Test")
            app.buttons["Créer"].tap()
        }
        snap(app, "02-people-list")

        // --- Détail personne : ajouter 3 photos de référence si aucune
        app.staticTexts["Test"].tap()
        snap(app, "03-person-detail")
        let needsReferences = app.staticTexts["Aucune photo de référence"].waitForExistence(timeout: 2)
        if needsReferences {
            app.navigationBars.buttons["Ajouter"].tap()
            // menu « + » : photothèque ou appareil photo
            let libraryOption = app.buttons["Choisir dans la photothèque"]
            XCTAssertTrue(libraryOption.waitForExistence(timeout: 3), "option photothèque absente du menu")
            libraryOption.tap()
            // visages personne A = 3e/4e/5e en partant de la fin
            // (les 2 dernières photos ajoutées sont la personne B)
            try selectPhotosInPicker(app, endOffsets: [3, 4, 5], label: "refs")
            // attendre la fin de l'analyse (badges/progress disparaissent)
            sleep(5)
        }
        snap(app, "04-person-references")
        app.navigationBars.buttons.firstMatch.tap()  // back

        // --- Onglet TimeFaces : ouvrir un projet (nouveau ou existant)
        app.tabBars.buttons["TimeFaces"].tap()
        snap(app, "05-timeface-list")
        if app.cells.firstMatch.waitForExistence(timeout: 2) {
            tapCenter(app.cells.firstMatch)  // recharge le TimeFace existant
        } else {
            let newButton = app.buttons.matching(
                NSPredicate(format: "label CONTAINS 'Nouveau TimeFace'")
            ).firstMatch
            XCTAssertTrue(newButton.waitForExistence(timeout: 3), "bouton Nouveau TimeFace absent")
            tapCenter(newButton)
        }
        snap(app, "05b-timeface-editor")

        // Sélectionner la personne dans le Picker (tap par coordonnées :
        // les éléments de Form sont parfois signalés non-hittables)
        let personRow = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'Visage à suivre'")
        ).firstMatch
        XCTAssertTrue(personRow.waitForExistence(timeout: 5), "ligne du Picker personne absente")
        tapCenter(personRow)
        snap(app, "06-person-picker")
        let testOption = app.buttons["Test"].exists ? app.buttons["Test"] : app.staticTexts["Test"]
        if testOption.waitForExistence(timeout: 3) {
            tapCenter(testOption)
        }
        snap(app, "07-person-chosen")

        // Sélectionner les photos sources :
        // - projet neuf → bouton « Sélectionner des photos » dans l'éditeur
        // - projet existant → liste des photos puis bouton « + »
        let selectButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Choisir des photos'")
        ).firstMatch
        if selectButton.waitForExistence(timeout: 3) {
            tapCenter(selectButton)
            allowPhotosPermissionIfAsked()
            // les 7 dernières = 5×personne A + 2×personne B (B sera écartée)
            try selectPhotosInPicker(app, endOffsets: Array(1...7), label: "sources")
            // l'app pousse automatiquement la liste : l'analyse s'y déroule
            // en direct → attendre la fin puis revenir à l'éditeur
            snap(app, "08a-live-analysis")
            for _ in 0..<60 where app.staticTexts["Analyse…"].firstMatch.exists {
                sleep(1)
            }
            app.navigationBars.buttons.firstMatch.tap()  // retour éditeur
        } else {
            let existingLink = app.buttons.matching(
                NSPredicate(format: "label CONTAINS 'photo sélectionnée'")
            ).firstMatch
            XCTAssertTrue(existingLink.waitForExistence(timeout: 5), "ni sélection ni liste de photos")
            tapCenter(existingLink)
            // le « + » est un menu : Ajouter des photos / Ajouter un album
            let menuButton = app.navigationBars.buttons["Ajouter"]
            XCTAssertTrue(menuButton.waitForExistence(timeout: 5), "bouton + absent de la liste")
            tapCenter(menuButton)
            let addButton = app.buttons["Ajouter des photos"]
            XCTAssertTrue(addButton.waitForExistence(timeout: 3), "option photos absente du menu")
            tapCenter(addButton)
            // photos déjà présélectionnées → valider sans re-taper (toggle)
            try confirmPicker(app, label: "sources-plus")
            app.navigationBars.buttons.firstMatch.tap()  // retour éditeur
        }
        snap(app, "08-sources-picked")

        // L'analyse à l'import doit aboutir au lien vers la liste des photos
        let listLink = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'photo sélectionnée'")
        ).firstMatch
        XCTAssertTrue(listLink.waitForExistence(timeout: 60), "analyse des sources non terminée")
        tapCenter(listLink)
        sleep(3)  // chargement des vignettes
        snap(app, "08b-source-list")

        // Tri façon Tinder des photos à vérifier : garder la première via ✓
        let reviewButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Vérifier maintenant' OR label CONTAINS 'à trier'")
        ).firstMatch
        if reviewButton.waitForExistence(timeout: 3) {
            let before = reviewButton.label
            tapCenter(reviewButton)
            sleep(2)
            snap(app, "08r-review-swipe")
            let keepButton = app.buttons["checkmark"]
            if keepButton.waitForExistence(timeout: 3) {
                tapCenter(keepButton)  // garder → forceInclude
                sleep(1)
                snap(app, "08r-after-keep")
            }
            if app.buttons["Fermer"].exists {
                app.buttons["Fermer"].tap()
            }
            // le compte de photos à trier doit avoir diminué
            if reviewButton.exists {
                XCTAssertNotEqual(reviewButton.label, before, "le tri n'a pas réduit la file")
            }
        }

        // Mode « Liste » (ordre manuel). Le drag de réordonnancement
        // (appui long + glisser) a été validé manuellement et son mapping
        // est testé unitairement — le geste est trop fragile à automatiser
        // (XCUITest perd ses snapshots pendant les re-renders async).
        app.buttons["Liste"].tap()
        sleep(2)
        snap(app, "08c-liste-mode")
        app.navigationBars.buttons.firstMatch.tap()  // back

        // --- Générer (en bas du Form : scroller jusqu'à le voir)
        let generate = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Générer'")
        ).firstMatch
        for _ in 0..<4 where !generate.exists {
            app.swipeUp()
        }
        XCTAssertTrue(generate.waitForExistence(timeout: 3), "bouton Générer absent")
        XCTAssertTrue(generate.isEnabled, "bouton Générer désactivé — conditions non remplies")
        snap(app, "09-before-generate")
        tapCenter(generate)
        sleep(2)
        snap(app, "10-after-generate-2s")

        // La vue de progression/résultat doit être visible
        let progressOrResult = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'Recherche du visage' OR label CONTAINS 'Création des frames' OR label CONTAINS 'Préparation' OR label CONTAINS 'dans le montage' OR label CONTAINS 'Échec'")
        ).firstMatch
        XCTAssertTrue(progressOrResult.waitForExistence(timeout: 10),
                      "rien ne s'affiche après Générer")
        sleep(20)  // laisse le pipeline tourner
        snap(app, "11-final")
    }

    /// Sélectionne des photos dans le PHPicker en comptant depuis la FIN de la
    /// grille (offset 1 = dernière photo), puis valide. Les photos de test
    /// (addmedia) sont les plus récentes, donc en bas de la grille.
    @MainActor
    private func selectPhotosInPicker(_ app: XCUIApplication, endOffsets: [Int], label: String) throws {
        let grid = app.scrollViews.firstMatch
        XCTAssertTrue(grid.waitForExistence(timeout: 10), "picker photos non affiché (\(label))")
        sleep(2)  // laisse la grille se peupler
        grid.swipeUp()
        grid.swipeUp()
        sleep(3)  // vignettes du picker en cours de chargement → hiérarchie instable
        snap(app, "picker-\(label)")

        // isHittable est peu fiable sur la vue distante du picker →
        // filtre par cadre visible dans la fenêtre (cellules carrées de grille).
        // exists d'abord : la grille se re-rend pendant l'énumération et les
        // snapshots d'éléments disparus lèvent une erreur sinon.
        let appFrame = app.frame
        let visible = app.scrollViews.images.allElementsBoundByIndex.filter { element in
            guard element.exists else { return false }
            let frame = element.frame
            return frame.height > 40 && appFrame.insetBy(dx: 0, dy: 40).contains(frame)
        }
        let required = endOffsets.max() ?? 0
        XCTAssertGreaterThanOrEqual(visible.count, required,
                                    "pas assez de photos visibles (\(visible.count)/\(required)) dans le picker (\(label))")
        guard visible.count >= required else { throw XCTSkip("grille picker inexploitable") }
        for offset in endOffsets {
            // tap par coordonnées : contourne le check de hittabilité,
            // peu fiable sur la vue distante du picker
            visible[visible.count - offset]
                .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .tap()
        }
        snap(app, "picker-\(label)-selected")

        // Bouton de validation (EN/FR)
        for title in ["Add", "Ajouter", "Done", "OK", "Terminé"] {
            let button = app.buttons[title]
            if button.exists && button.isHittable {
                button.tap()
                return
            }
        }
        XCTFail("bouton de validation du picker introuvable (\(label))")
    }

    /// Valide le picker tel quel (sélection préexistante), sans toucher à la grille.
    @MainActor
    private func confirmPicker(_ app: XCUIApplication, label: String) throws {
        let grid = app.scrollViews.firstMatch
        XCTAssertTrue(grid.waitForExistence(timeout: 10), "picker photos non affiché (\(label))")
        sleep(1)
        snap(app, "picker-\(label)")
        for title in ["Add", "Ajouter", "Done", "OK", "Terminé"] {
            let button = app.buttons[title]
            if button.exists && button.isHittable {
                button.tap()
                return
            }
        }
        XCTFail("bouton de validation du picker introuvable (\(label))")
    }

    @MainActor
    private func allowPhotosPermissionIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for title in ["Allow Access to All Photos", "Autoriser l'accès à toutes les photos",
                      "Allow Full Access", "Autoriser l'accès complet"] {
            let button = springboard.buttons[title]
            if button.waitForExistence(timeout: 3) {
                button.tap()
                return
            }
        }
    }

    @MainActor
    private func tapCenter(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    @MainActor
    private func snap(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
