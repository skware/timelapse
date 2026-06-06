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

        // Sélectionner les photos sources
        let selectButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Sélectionner des photos' OR label CONTAINS 'photo sélectionnée'")
        ).firstMatch
        XCTAssertTrue(selectButton.waitForExistence(timeout: 3), "bouton de sélection sources absent")
        tapCenter(selectButton)

        // Dialogue de permission éventuel (springboard, libellés EN/FR)
        allowPhotosPermissionIfAsked()

        // les 7 dernières = 5×personne A + 2×personne B (B sera écartée)
        try selectPhotosInPicker(app, endOffsets: Array(1...7), label: "sources")
        snap(app, "08-sources-picked")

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
        sleep(1)
        snap(app, "picker-\(label)")

        // isHittable est peu fiable sur la vue distante du picker →
        // filtre par cadre visible dans la fenêtre (cellules carrées de grille)
        let appFrame = app.frame
        let visible = app.scrollViews.images.allElementsBoundByIndex.filter { element in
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
