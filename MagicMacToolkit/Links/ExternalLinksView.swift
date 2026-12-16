import SwiftUI

struct ExternalLinksView: View {
    @ObservedObject var system: SystemLinks
    let browsers: [Browser]
    @State private var confirm = false

    private var active: Bool { !system.routes.intercepted.isEmpty }
    private var partial: Bool { system.routes.intercepted.count == 1 }

    private var normalBrowser: String {
        let ids = Set(system.forwarders(in: browsers).map(\.id))
        return ids.count == 1 ? ids.first ?? "" : ""
    }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Color.magic).frame(width: 26)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Enlaces externos").fontWeight(.semibold)
                        Text(description)
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    if system.changing {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Esperando a macOS…").font(.callout)
                        }
                    } else {
                        Button(active ? "Desactivar…" : "Activar…") { confirm = true }
                    }
                }
                if active {
                    Divider()
                    HStack {
                        Picker("Clic normal", selection: Binding(get: { normalBrowser }, set: { system.choose($0) })) {
                            if normalBrowser.isEmpty {
                                Text(system.forwarders(in: browsers).count == 2 ? "Según el protocolo" : "Elegí navegador").tag("")
                            }
                            ForEach(browsers) { browser in Text(browser.name).tag(browser.id) }
                        }
                        if partial {
                            Button("Completar activación…") { change(true) }
                        }
                    }.disabled(system.changing)
                }
                if let problem = system.problem {
                    Text(problem).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(18)
        }
        .alert(active ? "¿Volver al navegador habitual?" : "¿Usar Magic Mac Toolkit como navegador predeterminado?",
               isPresented: $confirm) {
            Button("Cancelar", role: .cancel) {}
            Button(active ? "Desactivar" : "Continuar") { change(!active) }
        } message: {
            Text(active
                 ? "macOS volverá a enviar los enlaces directamente al navegador elegido para el clic normal."
                 : "Los enlaces web externos pasarán por esta app. El atajo abre el selector y el clic normal se reenvía a tu navegador habitual. Podés revertir el cambio acá.")
        }
    }

    private var description: String {
        if partial { return "Solo se reciben enlaces \(system.routes.intercepted[0].uppercased())." }
        if active { return "Magic Mac Toolkit recibe los enlaces web que otras apps envían a macOS." }
        return "Para WhatsApp y otras apps que no muestran el enlace a Accesibilidad. Requiere cambiar el navegador predeterminado."
    }

    private func change(_ value: Bool) {
        Task { await system.change(activate: value, browsers: browsers) }
    }
}
