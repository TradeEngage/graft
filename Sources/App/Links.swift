import AppKit
import Foundation
import SwiftUI

/// The addresses this app sends people to. A build already installed keeps
/// whatever it was compiled with, so these change only with care.
enum Links {
    static let site = URL(string: "https://tradeengage-graft.vercel.app/")!
    static let source = URL(string: "https://github.com/TradeEngage/graft")!
    static let releases = URL(string: "https://github.com/TradeEngage/graft/releases")!
    static let newIssue = URL(string: "https://github.com/TradeEngage/graft/issues/new")!

    static func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}

/// A quiet text link for the sidebar's footer. Underlined only under the
/// pointer, because two permanently underlined words at the foot of a sidebar
/// read as an error message rather than an invitation.
struct FooterLink: View {
    let title: String
    let icon: String
    let iconTint: Color?
    let url: URL
    let help: String

    @State private var hovering = false

    init(_ title: String, icon: String, iconTint: Color? = nil, url: URL, help: String) {
        self.title = L10n.text(title)
        self.icon = icon
        self.iconTint = iconTint
        self.url = url
        self.help = L10n.text(help)
    }

    var body: some View {
        let text = hovering ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
        Button { Links.open(url) } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon).foregroundStyle(iconTint.map { AnyShapeStyle($0) } ?? text)
            }
                .font(.callout)
                .foregroundStyle(text)
                .underline(hovering)
                .fixedSize()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}

/// The Help menu. SwiftUI's own offers a single item that says help isn't
/// available, which on a Mac reads as an app nobody looks after.
struct GraftHelpCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button(L10n.text("TradeEngage Graft Help")) { Links.open(Links.site) }
            Button(L10n.text("Release Notes")) { Links.open(Links.releases) }
            Divider()
            Button(L10n.text("Report a Problem…")) { Links.open(Links.newIssue) }
            Button(L10n.text("View Source on GitHub")) { Links.open(Links.source) }
        }
    }
}
