//
//  PeopleListView.swift
//  Timelapse
//

import SwiftUI
import SwiftData

struct PeopleListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Person.createdAt) private var people: [Person]
    @State private var isAddingPerson = false
    @State private var newPersonName = ""

    var body: some View {
        NavigationStack {
            Group {
                if people.isEmpty {
                    ContentUnavailableView(
                        "Aucune personne",
                        systemImage: "person.crop.circle.badge.plus",
                        description: Text("Créez une personne et ajoutez-lui des photos de référence pour pouvoir générer des montages.")
                    )
                } else {
                    List {
                        ForEach(people) { person in
                            NavigationLink(value: person) {
                                PersonRow(person: person)
                            }
                        }
                        .onDelete(perform: deletePeople)
                    }
                }
            }
            .navigationTitle("Personnes")
            .navigationDestination(for: Person.self) { person in
                PersonDetailView(person: person)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Ajouter", systemImage: "plus") {
                        newPersonName = ""
                        isAddingPerson = true
                    }
                }
            }
            .alert("Nouvelle personne", isPresented: $isAddingPerson) {
                TextField("Nom", text: $newPersonName)
                Button("Annuler", role: .cancel) {}
                Button("Créer") {
                    let trimmed = newPersonName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    modelContext.insert(Person(name: trimmed))
                }
            } message: {
                Text("Le nom de la personne à reconnaître dans vos photos.")
            }
        }
    }

    private func deletePeople(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(people[index])
        }
    }
}

private struct PersonRow: View {
    let person: Person

    var body: some View {
        HStack(spacing: 12) {
            if let thumbnailData = person.references.first?.thumbnailData,
               let uiImage = UIImage(data: thumbnailData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(Circle())
            } else {
                Image(systemName: "person.crop.circle")
                    .resizable()
                    .frame(width: 44, height: 44)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading) {
                Text(person.name)
                    .font(.headline)
                Text("^[\(person.references.count) photo de référence](inflect: true)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    PeopleListView()
        .modelContainer(for: [Person.self, ReferenceFace.self], inMemory: true)
}
