import SwiftUI
import ServiceManagement

extension Color {
    static let magic = Color(red: 0.36, green: 0.32, blue: 0.92)
    static let card = Color(nsColor: .controlBackgroundColor)
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.095)))
    }
}

struct ToolkitView: View {
    let modules: [any ToolkitModule]
    @ObservedObject var manager: WindowManager
    @State private var selection = "windows"

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Magic Mac").font(.system(size: 16, weight: .bold))
                        Text("Toolkit").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 5).padding(.bottom, 26)
                sectionTitle("Módulos")
                ForEach(modules, id: \.id) { module in
                    navigation(module.name, module.symbol, module.id)
                }
                sectionTitle("Aplicación").padding(.top, 20)
                navigation("Actividad", "waveform.path.ecg", "activity")
                navigation("Ajustes", "gearshape", "settings")
                Spacer()
                HStack {
                    Text("Versión \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { NSApp.terminate(nil) } label: {
                        Image(systemName: "power").foregroundStyle(.secondary).frame(width: 24, height: 24)
                    }.buttonStyle(.plain).help("Salir de Magic Mac Toolkit").accessibilityLabel("Salir")
                }.padding(.horizontal, 10)
            }
            .padding(.horizontal, 12).padding(.top, 49).padding(.bottom, 15)
            .frame(width: 192)
            .background(SidebarMaterial())
            Divider()
            Group {
                if let module = modules.first(where: { $0.id == selection }) {
                    module.makeView()
                } else if selection == "activity" {
                    ActivityView(manager: manager)
                } else {
                    SettingsView(manager: manager)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .tint(.magic)
        .ignoresSafeArea()
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 11).padding(.bottom, 3)
    }

    private func navigation(_ label: String, _ symbol: String, _ key: String) -> some View {
        Button { selection = key } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                    .frame(width: 20).foregroundStyle(selection == key ? Color.white : Color.secondary)
                Text(label).font(.system(size: 13, weight: selection == key ? .semibold : .regular))
                Spacer()
            }
            .foregroundStyle(selection == key ? Color.white : Color.primary)
            .padding(.horizontal, 10).frame(height: 34)
            .background(selection == key ? Color.magic : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == key ? .isSelected : [])
    }
}

private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .sidebar
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct PageHeading: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 25, weight: .bold))
            Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ActivityView: View {
    @ObservedObject var manager: WindowManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PageHeading(title: "Actividad", detail: "Últimos eventos del gestor de ventanas en esta sesión.")
                Panel {
                    VStack(spacing: 0) {
                        ForEach(manager.activity) { event in
                            if event.id != manager.activity.first?.id { Divider().padding(.leading, 46) }
                            HStack(spacing: 12) {
                                Image(systemName: event.symbol).foregroundStyle(Color.magic).frame(width: 20)
                                Text(event.text)
                                Spacer()
                                Text(event.time, style: .time).monospacedDigit().foregroundStyle(.secondary)
                            }.padding(15)
                        }
                    }
                }
            }.padding(30).padding(.top, 6)
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var manager: WindowManager
    @State private var login = SMAppService.mainApp.status
    @State private var message: String?
    @State private var confirm = false
    @State private var changingLogin = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeading(title: "Ajustes", detail: "Configuración de Magic Mac Toolkit en esta Mac.")
                Panel {
                    VStack(alignment: .leading, spacing: 16) {
                        Toggle(isOn: Binding(get: { login == .enabled || login == .requiresApproval }, set: changeLogin)) {
                            setting("Abrir al iniciar sesión", "Mantiene el gestor disponible desde la barra de menús.")
                        }.toggleStyle(.switch).disabled(changingLogin)
                        if login == .requiresApproval {
                            Button("Autorizar en Ítems de inicio…") { SMAppService.openSystemSettingsLoginItems() }
                        }
                        if let message { Text(message).font(.callout).foregroundStyle(.orange) }
                        Divider()
                        HStack {
                            setting("Accesibilidad", manager.trusted ? "Permiso concedido." : "Falta permiso para leer y mover ventanas.")
                            Spacer()
                            Button("Abrir Ajustes del Sistema…") { manager.openAccessibility() }
                        }
                    }.padding(18)
                }
                Text("Datos locales").font(.headline).padding(.bottom, -10)
                Panel {
                    VStack(alignment: .leading, spacing: 15) {
                        setting("Posiciones guardadas", "Se guarda el monitor, la posición y el tamaño de cada ventana. Los títulos e identificadores se convierten en hashes para reconocer ventanas sin guardar el texto original.")
                        Divider()
                        HStack {
                            Text("Al borrar las posiciones, el gestor quedará en pausa.").foregroundStyle(.secondary)
                            Spacer()
                            Button("Borrar posiciones…", role: .destructive) { confirm = true }
                        }
                    }.padding(18)
                }
            }.padding(30).padding(.top, 6)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = SMAppService.mainApp.status
        }
        .alert("¿Borrar todas las posiciones?", isPresented: $confirm) {
            Button("Cancelar", role: .cancel) {}
            Button("Borrar y pausar", role: .destructive) { manager.eraseMemory() }
        } message: {
            Text("Se eliminarán las distribuciones de todas las pantallas. Esta acción no se puede deshacer.")
        }
    }

    private func setting(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).fontWeight(.medium)
            Text(text).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func changeLogin(_ enabled: Bool) {
        changingLogin = true
        Task {
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
                message = nil
            } catch { message = error.localizedDescription }
            login = SMAppService.mainApp.status
            changingLogin = false
        }
    }
}
