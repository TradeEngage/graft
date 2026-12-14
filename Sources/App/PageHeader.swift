import AppKit
import SwiftUI

/// The top of every page in the main window: its icon and name, what it is
/// about behind an info button, and its own controls on the right. The
/// window's title bar says nothing: the app's name is already the window.
struct PageHeader<Controls: View>: View {
    let title: String
    var icon: String?
    var image: NSImage?
    var subtitle: String?
    var info: String?
    var id: String
    @ViewBuilder var controls: () -> Controls

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let image {
                    Image(nsImage: image).resizable().frame(width: 18, height: 18).accessibilityHidden(true)
                } else if let icon {
                    Image(systemName: icon).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                Text(title).font(.headline).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                if let info {
                    InfoButton(info, about: title, id: "\(id)-info")
                }
                Spacer(minLength: 4)
                controls()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .identified("\(id).header")
            Divider()
        }
    }
}

extension PageHeader where Controls == EmptyView {
    init(title: String, icon: String? = nil, image: NSImage? = nil, subtitle: String? = nil,
         info: String? = nil, id: String) {
        self.init(title: title, icon: icon, image: image, subtitle: subtitle, info: info, id: id) { EmptyView() }
    }
}

extension View {
    /// No title in the title bar: each page names itself in its header.
    @ViewBuilder func untitledWindow() -> some View {
        if #available(macOS 15.0, *) {
            toolbar(removing: .title)
        } else {
            navigationTitle("")
        }
    }
}
