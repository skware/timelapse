//
//  TimelapseApp.swift
//  Timelapse
//
//  Created by Pierre Cossard on 05/06/2026.
//

import SwiftUI
import SwiftData

@main
struct TimelapseApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: [Person.self, ReferenceFace.self, TimeFaceProject.self])
    }
}
