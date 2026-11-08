import Foundation
import SwiftUI

/// 用户自定义 AI 长文模板。
struct CustomTemplate: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var instruction: String
}

@MainActor
final class CustomTemplates: ObservableObject {
    static let shared = CustomTemplates()
    @Published var items: [CustomTemplate] = [] {
        didSet { save() }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: "ai.customTemplates"),
           let list = try? JSONDecoder().decode([CustomTemplate].self, from: data) {
            items = list
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: "ai.customTemplates")
        }
    }

    func add(name: String, instruction: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        let i = instruction.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !i.isEmpty else { return }
        items.append(CustomTemplate(name: n, instruction: i))
    }

    func remove(_ id: UUID) { items.removeAll { $0.id == id } }
}
