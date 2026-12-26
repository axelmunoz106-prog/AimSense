import SwiftUI

/// Visor de los registros: hora, nivel, módulo y mensaje.
struct LogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [String] = []

    var body: some View {
        NavigationStack {
            List(lines.reversed(), id: \.self) { l in
                Text(l)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
            }
            .listStyle(.plain)
            .navigationTitle("Registros")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Borrar") {
                        Log.clear()
                        lines = Log.lines
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Copiar") {
                        UIPasteboard.general.string = Log.lines.joined(separator: "\n")
                    }
                    Button("Listo") { dismiss() }
                }
            }
            .onAppear { lines = Log.lines }
        }
    }
}
