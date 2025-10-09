import SwiftUI
import AppKit

struct MenuBarContent: View {
    @ObservedObject var manager: LayoutManager

    private func getShortcutString(for layoutName: String) -> String {
        manager.layouts[layoutName]?.shortcut?.displayString ?? ""
    }



    var body: some View {
        Button("Save Layout") {
            Task { await manager.saveLayout() }
        }

        let allLayouts = manager.layouts.sorted { $0.value.date > $1.value.date }
        Menu("Saved Layouts") {
            if allLayouts.isEmpty {
                Text("No saved layouts")
            } else {
                ForEach(allLayouts, id: \.key) { name, _ in
                    let shortcut = getShortcutString(for: name)
                    Menu {
                        Button("Load Layout") {
                            Task { await manager.loadLayout(name: name) }
                        }
                        Divider()
                        Button("Delete Layout") {
                            manager.deleteLayout(name: name)
                        }
                    } label: {
                        StyledMenuLabel(name: name, shortcut: shortcut)
                    }
                }
            }   
        }

        Divider()

        Button("Quit") {
            NSApplication.shared.terminate(nil)
        }
    }
}

struct StyledMenuLabel: View {
    let name: String
    let shortcut: String
    
    var body: some View {
        Text(createStyledText())
    }
    
    private func createStyledText() -> String {
        if shortcut.isEmpty {
            return name
        } else {
            // Use tab character for proper macOS menu alignment
            return "\(name)\t\(shortcut)"
        }
    }
}
