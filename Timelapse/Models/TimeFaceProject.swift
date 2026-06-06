//
//  TimeFaceProject.swift
//  Timelapse
//
//  Un « TimeFace » : projet de montage persisté — la personne suivie,
//  les photos sources sélectionnées et les réglages. Rechargeable à tout
//  moment pour éviter de tout re-sélectionner.
//

import Foundation
import SwiftData

@Model
final class TimeFaceProject {
    var name: String
    var createdAt: Date
    var updatedAt: Date
    /// Personne suivie (nil si supprimée depuis l'onglet Personnes).
    var person: Person?
    /// Photos sources sélectionnées, encodées en JSON ([SourcePhoto]).
    var sourcesData: Data?
    /// Réglages du montage, encodés en JSON (MontageSettings).
    var settingsData: Data?

    init(name: String, person: Person? = nil) {
        self.name = name
        self.createdAt = Date()
        self.updatedAt = Date()
        self.person = person
    }

    var sources: [SourcePhoto] {
        get {
            guard let sourcesData else { return [] }
            return (try? JSONDecoder().decode([SourcePhoto].self, from: sourcesData)) ?? []
        }
        set {
            sourcesData = try? JSONEncoder().encode(newValue)
        }
    }

    var settings: MontageSettings {
        get {
            guard let settingsData else { return MontageSettings() }
            return (try? JSONDecoder().decode(MontageSettings.self, from: settingsData)) ?? MontageSettings()
        }
        set {
            settingsData = try? JSONEncoder().encode(newValue)
        }
    }
}
