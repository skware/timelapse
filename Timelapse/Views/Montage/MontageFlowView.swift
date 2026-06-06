//
//  MontageFlowView.swift
//  Timelapse
//
//  Onglet TimeFaces : liste des projets persistés (personne + photos
//  sources + réglages) et navigation vers l'éditeur. Un TimeFace se
//  recharge tel quel — plus besoin de tout re-sélectionner.
//

import SwiftUI
import SwiftData

struct MontageFlowView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TimeFaceProject.updatedAt, order: .reverse) private var projects: [TimeFaceProject]
    @State private var path: [TimeFaceProject] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if projects.isEmpty {
                    ContentUnavailableView {
                        Label("Aucun TimeFace", systemImage: "film.stack")
                    } description: {
                        Text("Un TimeFace garde la personne suivie, les photos sources et les réglages d'un montage. Créez-en un pour commencer.")
                    } actions: {
                        Button("Nouveau TimeFace", systemImage: "plus") {
                            createProject()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else {
                    List {
                        ForEach(projects) { project in
                            NavigationLink(value: project) {
                                TimeFaceRow(project: project)
                            }
                        }
                        .onDelete(perform: deleteProjects)
                    }
                }
            }
            .navigationTitle("TimeFaces")
            .navigationDestination(for: TimeFaceProject.self) { project in
                TimeFaceEditorView(project: project)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Nouveau TimeFace", systemImage: "plus") {
                        createProject()
                    }
                }
            }
        }
    }

    private func createProject() {
        let number = projects.count + 1
        let project = TimeFaceProject(name: "TimeFace \(number)")
        modelContext.insert(project)
        path = [project]
    }

    private func deleteProjects(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(projects[index])
        }
    }
}

private struct TimeFaceRow: View {
    let project: TimeFaceProject

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(project.name)
                .font(.headline)
            HStack(spacing: 6) {
                if let person = project.person {
                    Label(person.name, systemImage: "person.crop.circle")
                } else {
                    Label("Personne à choisir", systemImage: "person.crop.circle.badge.questionmark")
                        .foregroundStyle(.orange)
                }
                Text("·")
                Text("^[\(project.sources.count) photo](inflect: true)")
                Text("·")
                Text(project.updatedAt, format: .dateTime.day().month().hour().minute())
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    MontageFlowView()
        .modelContainer(for: [Person.self, ReferenceFace.self, TimeFaceProject.self], inMemory: true)
}
