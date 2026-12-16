import SwiftUI

struct WindowsView: View {
    @ObservedObject var manager: WindowManager
    @State private var filterID: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center, spacing: 14) {
                    PageHeading(title: "Gestor de ventanas", detail: "Recuerda el monitor, la posición y el tamaño de cada ventana.")
                    Spacer(minLength: 0)
                    if !manager.trusted && manager.enabled {
                        Label("Falta permiso", systemImage: "lock.fill")
                            .font(.callout.weight(.medium)).foregroundStyle(.secondary).fixedSize()
                    } else {
                        Toggle(manager.status, isOn: Binding(get: { manager.enabled }, set: manager.setEnabled))
                            .fixedSize().toggleStyle(.switch).font(.callout.weight(.medium))
                            .disabled(manager.storageError != nil)
                            .accessibilityLabel("Activar gestor de ventanas")
                    }
                }
                DisplayMap(monitors: manager.monitors)
                if let error = manager.storageError {
                    notice("exclamationmark.triangle.fill", "No se puede usar la memoria local", error)
                } else if !manager.enabled {
                    notice("pause.circle.fill", "Gestor en pausa", "Las ventanas se quedan donde están. Al reanudar, se recuperan las posiciones guardadas.")
                } else if !manager.trusted {
                    permission
                } else {
                    positions
                }
            }
            .padding(30).padding(.top, 6)
        }
        .onChange(of: manager.monitors) { _, _ in filterID = nil }
    }

    private func notice(_ symbol: String, _ title: String, _ text: String) -> some View {
        Panel {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.headline)
                    Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(20)
        }
    }

    private var permission: some View {
        Panel {
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: "accessibility").font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Color.magic).frame(width: 46, height: 46)
                    .background(Color.magic.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 9) {
                    Text("Activá el permiso de Accesibilidad").font(.system(size: 16, weight: .semibold))
                    Text("Para guardar y restaurar tus ventanas, habilitá Magic Mac Toolkit en Ajustes del Sistema › Privacidad y seguridad › Accesibilidad.")
                        .foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    Button("Abrir Accesibilidad…") { manager.requestAccess() }
                        .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 6)
                }
            }.padding(22)
        }
    }

    private var visibleRows: [WindowRow] {
        manager.rows.filter { filterID == nil || $0.position.monitorID == filterID }
    }

    @ViewBuilder private var positions: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Posiciones guardadas").font(.system(size: 15, weight: .semibold))
                if manager.monitors.count > 1 {
                    Menu {
                        Button("Todas las pantallas") { filterID = nil }
                        ForEach(manager.monitors) { screen in
                            Button(screen.name) { filterID = screen.id }
                        }
                    } label: {
                        Image(systemName: filterID == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }.menuStyle(.borderlessButton).fixedSize().help("Filtrar por pantalla")
                }
                Spacer()
                Button("Guardar ahora") { manager.capture() }.disabled(!manager.ready)
                    .help("Reemplazar las posiciones con las de las ventanas abiertas")
                Button { manager.restore() } label: { Label("Restaurar", systemImage: "arrow.counterclockwise") }
                    .buttonStyle(.borderedProminent).disabled(!manager.ready || manager.rows.isEmpty)
            }
            if let feedback = manager.feedback { Text(feedback).font(.callout).foregroundStyle(.secondary) }
            if manager.failed > 0 {
                let count = manager.failed == 1 ? "una ventana" : "\(manager.failed) ventanas"
                Label("No se pudo confirmar la posición de \(count). Se conservó la última posición guardada.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
            }
            if visibleRows.isEmpty {
                let title = manager.settling ? "Esperando a las pantallas…" : "Sin posiciones guardadas"
                let detail = filterID == nil ? "Al abrir o mover una ventana compatible, su posición se guarda automáticamente." : "Todavía no hay ventanas guardadas en esta pantalla."
                notice("macwindow", title, detail)
            } else {
                Panel {
                    LazyVStack(spacing: 0) {
                        ForEach(visibleRows) { row in
                            if row.id != visibleRows.first?.id { Divider().padding(.leading, 54) }
                            WindowEntry(row: row, monitors: manager.monitors)
                        }
                    }
                }
            }
        }
    }
}

private struct WindowEntry: View {
    let row: WindowRow
    let monitors: [Monitor]
    @State private var icon: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon { Image(nsImage: icon).resizable() }
                else { Image(systemName: "macwindow").font(.title2) }
            }.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.app).fontWeight(.medium).lineLimit(1)
                if row.state != .open {
                    Text(row.state == .minimized ? "Minimizada" : "Inactiva").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            let index = monitors.firstIndex { $0.id == row.position.monitorID }
            Circle().fill(index.map(DisplayDrawing.color) ?? .secondary).frame(width: 7, height: 7)
            Text(row.position.monitorName).lineLimit(1).foregroundStyle(.secondary)
                .frame(maxWidth: 172, alignment: .leading)
            Text("\(Int(row.position.frame.width)) × \(Int(row.position.frame.height))")
                .foregroundStyle(.secondary).monospacedDigit().frame(width: 100, alignment: .trailing)
        }
        .font(.system(size: 12)).padding(.horizontal, 15).frame(height: 52)
        .help("Origen en puntos (\(Int(row.position.frame.minX)), \(Int(row.position.frame.minY)))")
        .onAppear {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: row.bundle) {
                icon = NSWorkspace.shared.icon(forFile: url.path)
            }
        }
    }
}
