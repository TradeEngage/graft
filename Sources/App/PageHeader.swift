import AppKit
import SwiftUI

/// The name of a page, its icon and what it is about behind an info button,
/// shown in the window's toolbar with the page's own controls on the right.
/// In the toolbar rather than above the page: there it sits at the top of the
/// window, every page's at one height, and the title bar says nothing else.
struct PageTitle: View {
    let title: String
    var icon: String?
    var image: NSImage?
    var subtitle: String?
    var info: String?
    var id: String

    var body: some View {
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
        }
        .padding(.horizontal, 4)
        .fixedSize()
        .identified("\(id).header")
    }
}

private struct PageHeader<Controls: View>: ViewModifier {
    let title: PageTitle
    let controls: () -> Controls

    func body(content: Content) -> some View {
        content.toolbar {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .navigation) { title }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.flexible)
                ToolbarItem(placement: .automatic) { controls() }
            } else {
                ToolbarItem(placement: .navigation) { title }
                ToolbarItem(placement: .primaryAction) { controls() }
            }
        }
    }
}

extension View {
    func pageHeader<Controls: View>(_ title: String, icon: String? = nil, image: NSImage? = nil,
                                    subtitle: String? = nil, info: String? = nil, id: String,
                                    @ViewBuilder controls: @escaping () -> Controls) -> some View {
        modifier(PageHeader(title: PageTitle(title: title, icon: icon, image: image, subtitle: subtitle,
                                             info: info, id: id), controls: controls))
    }

    func pageHeader(_ title: String, icon: String? = nil, image: NSImage? = nil, subtitle: String? = nil,
                    info: String? = nil, id: String) -> some View {
        pageHeader(title, icon: icon, image: image, subtitle: subtitle, info: info, id: id) { EmptyView() }
    }

    /// No title in the title bar: each page names itself in the toolbar.
    @ViewBuilder func untitledWindow() -> some View {
        if #available(macOS 15.0, *) {
            toolbar(removing: .title)
        } else {
            navigationTitle("")
        }
    }
}
