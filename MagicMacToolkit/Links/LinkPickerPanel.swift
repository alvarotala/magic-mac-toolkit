import SwiftUI
import AppKit

@MainActor
final class LinkPickerPanel: NSPanel {
    var didSelect: ((BrowserDestination) -> Void)?
    var didDismiss: (() -> Void)?
    private let model: LinkPickerModel
    override var canBecomeKey: Bool { true }

    init(link: URL, choices: [BrowserDestination], error: String?) {
        model = LinkPickerModel(link: link, choices: choices, error: error)
        let height = 90 + max(1, min(choices.count, 7)) * 49 + 40 + (error == nil ? 0 : 46)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 404, height: height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Abrir enlace con"
        isReleasedWhenClosed = false
        isOpaque = false
        hasShadow = true
        backgroundColor = .clear
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        model.choose = { [weak self] in self?.didSelect?($0) }
        model.cancel = { [weak self] in self?.orderOut(nil) }
        let view = NSHostingView(rootView: PickerContent(model: model))
        view.sizingOptions = []
        contentView = view
    }

    func present() {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let area = screen.visibleFrame.insetBy(dx: 10, dy: 10)
            let x = min(max(area.minX, mouse.x - frame.width / 2), area.maxX - frame.width)
            let y = min(max(area.minY, mouse.y - frame.height - 12), area.maxY - frame.height)
            setFrameOrigin(NSPoint(x: x, y: y))
        }
        makeKeyAndOrderFront(nil)
    }

    override func resignKey() {
        super.resignKey()
        if isVisible { orderOut(nil) }
    }

    override func orderOut(_ sender: Any?) {
        let notify = didDismiss
        didDismiss = nil
        super.orderOut(sender)
        notify?()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            switch event.keyCode {
            case 53: orderOut(nil)
            case 125: model.move(1)
            case 126: model.move(-1)
            case 36, 76: model.select(model.selected)
            default:
                if let key = event.charactersIgnoringModifiers, let number = Int(key),
                   (1...9).contains(number) {
                    model.select(number - 1)
                } else if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "w" {
                    orderOut(nil)
                } else {
                    super.sendEvent(event)
                }
            }
        } else {
            super.sendEvent(event)
        }
    }
}

@MainActor
final class LinkPickerModel: ObservableObject {
    let link: URL
    let choices: [BrowserDestination]
    let error: String?
    @Published var selected = 0
    var choose: ((BrowserDestination) -> Void)?
    var cancel: (() -> Void)?

    init(link: URL, choices: [BrowserDestination], error: String?) {
        self.link = link
        self.choices = choices
        self.error = error
    }

    func move(_ step: Int) {
        guard !choices.isEmpty else { return }
        selected = (selected + step + choices.count) % choices.count
    }

    func select(_ index: Int) {
        guard choices.indices.contains(index) else { return }
        choose?(choices[index])
    }

    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.absoluteString, forType: .string)
        cancel?()
    }
}

private struct PickerContent: View {
    @ObservedObject var model: LinkPickerModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "link").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.magic).frame(width: 38, height: 38)
                    .background(Color.magic.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Abrir enlace con…").font(.system(size: 16, weight: .semibold))
                    Text(verbatim: model.link.host ?? "").foregroundStyle(.secondary)
                        .font(.callout).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Button { model.copy() } label: {
                    Image(systemName: "doc.on.doc").frame(width: 24, height: 28)
                }.help("Copiar enlace").accessibilityLabel("Copiar enlace")
                Button { model.cancel?() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 16)).frame(width: 20, height: 28)
                }.help("Cancelar").accessibilityLabel("Cancelar")
            }.buttonStyle(.plain).padding(.horizontal, 18).frame(height: 78)
            Divider().padding(.horizontal, 14)
            if let error = model.error {
                Text(error).font(.callout).foregroundStyle(.orange).lineLimit(2)
                    .padding(.horizontal, 16).frame(height: 46)
            }
            if model.choices.isEmpty {
                Text("No se encontraron navegadores compatibles.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(model.choices.enumerated()), id: \.element.id) { index, choice in
                                row(choice, index: index).id(index)
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: model.selected) { _, index in proxy.scrollTo(index) }
                }.padding(.horizontal, 10).padding(.top, 8)
            }
            HStack(spacing: 14) {
                Text("↑ ↓  Elegir")
                Text("↩  Abrir")
                Spacer()
                Text("esc  Cancelar")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20).frame(height: 40)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(.primary.opacity(0.12)))
    }

    private func row(_ item: BrowserDestination, index: Int) -> some View {
        let selected = index == model.selected
        return Button { model.select(index) } label: {
            HStack(spacing: 11) {
                BrowserIcon(browser: item.browser, size: 32)
                Text(item.browser.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                if let profile = item.profile {
                    HStack(spacing: 5) {
                        Image(systemName: "person.crop.circle")
                        Text(verbatim: profile.name).lineLimit(1).truncationMode(.middle)
                    }.font(.system(size: 12)).foregroundStyle(selected ? Color.white : .secondary)
                }
                if index < 9 {
                    Text("\(index + 1)").font(.system(size: 11, weight: .medium, design: .rounded))
                        .frame(width: 19, height: 19)
                        .background((selected ? Color.white : .primary).opacity(selected ? 0.2 : 0.07),
                                    in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .padding(.horizontal, 12).frame(height: 47)
            .foregroundStyle(selected ? Color.white : .primary)
            .background(selected ? Color.magic : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).frame(height: 49)
        .onHover { if $0 { model.selected = index } }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
