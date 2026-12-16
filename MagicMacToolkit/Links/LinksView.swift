import SwiftUI

struct BrowserIcon: View {
    let browser: Browser
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: browser.url.path))
            .resizable().interpolation(.high).frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct LinksView: View {
    @ObservedObject var manager: LinkManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    PageHeading(title: "Selector de navegador", detail: "Elegí con qué navegador y perfil abrir un enlace.")
                    Spacer(minLength: 0)
                    Toggle(manager.enabled ? "Activado" : "En pausa",
                           isOn: Binding(get: { manager.enabled }, set: manager.setEnabled))
                        .fixedSize().toggleStyle(.switch).font(.callout.weight(.medium))
                        .accessibilityLabel("Activar atajo de enlaces")
                }
                Panel {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 10) {
                            Image(systemName: "cursorarrow.click.2")
                                .font(.system(size: 23, weight: .medium)).foregroundStyle(Color.magic)
                                .frame(width: 42, height: 42)
                                .background(Color.magic.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Atajo del selector").fontWeight(.semibold)
                                Text("Mantené la tecla al hacer clic en un enlace.").font(.callout)
                                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Picker("Tecla modificadora", selection: Binding(get: { manager.modifier },
                                                                           set: manager.setModifier)) {
                                ForEach(LinkModifier.allCases, id: \.self) { option in
                                    Text(option.label).tag(option)
                                }
                            }.labelsHidden().frame(width: 156).disabled(!manager.enabled)
                            Text("+ clic").foregroundStyle(.secondary).fixedSize()
                        }
                        Divider()
                        status
                    }.padding(18)
                }
                ExternalLinksView(system: manager.systemLinks, browsers: manager.browsers)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Navegadores").font(.system(size: 15, weight: .semibold))
                        Button { manager.reload() } label: {
                            Image(systemName: "arrow.clockwise").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).help("Actualizar navegadores y perfiles")
                            .accessibilityLabel("Actualizar navegadores y perfiles")
                        Spacer()
                        Button { manager.example() } label: { Label("Probar selector", systemImage: "arrow.up.forward.square") }
                            .buttonStyle(.borderedProminent).disabled(manager.browsers.isEmpty)
                            .help("Mostrar el selector con example.com")
                    }
                    Panel {
                        VStack(spacing: 0) {
                            if manager.browsers.isEmpty {
                                Text("No se encontraron navegadores compatibles.").foregroundStyle(.secondary).padding(18)
                            }
                            ForEach(manager.browsers) { browser in
                                if manager.browsers.first?.id != browser.id { Divider().padding(.leading, 64) }
                                browserRow(browser)
                            }
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "info.circle")
                        Text("Si una app no comparte el enlace con Accesibilidad, copialo y elegí «Abrir enlace copiado» en la barra de menús.")
                            .fixedSize(horizontal: false, vertical: true)
                    }.foregroundStyle(.secondary).font(.callout).lineSpacing(2)
                }
            }.padding(30).padding(.top, 6)
        }
        .onAppear { manager.reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            manager.reload()
        }
    }

    @ViewBuilder private var status: some View {
        switch manager.status {
        case .active:
            Label("El atajo está activo. El clic normal abre tu navegador habitual.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.secondary, .green).font(.callout)
        case .paused:
            Label("El atajo está en pausa. Podés seguir abriendo enlaces copiados.", systemImage: "pause.circle")
                .foregroundStyle(.secondary).font(.callout)
        case .permission:
            HStack {
                Text("Se necesita Accesibilidad para detectar enlaces.").font(.callout)
                Spacer()
                Button("Mostrar app") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                    .help("Mostrar esta copia en Finder para autorizarla si macOS aún muestra una versión anterior")
                Button("Abrir Accesibilidad…") { manager.requestPermission() }
            }
        case .unavailable:
            HStack {
                Text("macOS no permitió detectar los clics. Revisá Accesibilidad o reiniciá la app.").font(.callout)
                Spacer()
                Button("Reintentar") { manager.refreshCapture() }
            }
        }
    }

    private func browserRow(_ browser: Browser) -> some View {
        HStack(spacing: 12) {
            BrowserIcon(browser: browser, size: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(browser.name).fontWeight(.medium)
                if browser.profiles.count > 1 {
                    Text(verbatim: browser.profiles.map(\.name).joined(separator: "  ·  "))
                        .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                } else if browser.id == "com.apple.Safari" {
                    Text("Safari elige el perfil según sus ajustes.").font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !browser.profiles.isEmpty {
                let count = browser.profiles.count
                Text(count == 1 ? "1 perfil" : "\(count) perfiles")
                    .font(.callout).foregroundStyle(.secondary).fixedSize()
            }
        }.padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 64)
    }
}
