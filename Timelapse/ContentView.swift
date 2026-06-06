//
//  ContentView.swift
//  Timelapse
//
//  Created by Pierre Cossard on 05/06/2026.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    var body: some View {
        TabView {
            Tab("Personnes", systemImage: "person.2") {
                PeopleListView()
            }
            Tab("TimeFaces", systemImage: "film.stack") {
                MontageFlowView()
            }
        }
        .preferredColorScheme(.dark)  // thème sombre
        .tint(.orange)
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Person.self, ReferenceFace.self, TimeFaceProject.self], inMemory: true)
}
