//
//  Person.swift
//  Timelapse
//

import Foundation
import SwiftData

/// Une personne dont on veut créer des montages : un nom + des photos de référence
/// servant à reconnaître son visage dans les photos sources.
@Model
final class Person {
    var id: UUID
    var name: String
    var createdAt: Date
    @Relationship(deleteRule: .cascade, inverse: \ReferenceFace.person)
    var references: [ReferenceFace]
    /// Prototype d'identité : moyenne L2-normalisée des embeddings des références,
    /// recalculé à chaque modification des références. Encodé via EmbeddingCodec.
    var prototypeEmbedding: Data?

    init(name: String) {
        self.id = UUID()
        self.name = name
        self.createdAt = Date()
        self.references = []
    }
}
