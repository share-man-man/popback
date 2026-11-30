import AppKit
import CoreGraphics
import SwiftUI

/// Dedicated structured URL inspector previewer for link clips.
@MainActor
struct LinkClipPreviewer: ClipPreviewer {
    /// Canonical previewer identifier.
    let id: ClipPreviewerID = .link

    /// Matches link clips carrying non-empty URL text.
    /// - Parameter item: Candidate clipboard item.
    func matches(_ item: ClipboardItem) -> Bool {
        guard item.contentType == .url, let text = item.textContent else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Sizes the popover compactly for simple URLs and expands slightly when query parameters are present.
    /// - Parameters:
    ///   - item: Link clipboard item.
    ///   - session: Active Quick Look session.
    ///   - maxSize: Maximum allowed popover dimensions.
    func preferredSize(for item: ClipboardItem, session: QuickLookSession, maxSize: CGSize) -> CGSize {
        /// Parsed URL components used to check for query items.
        let queryCount = URLComponents(string: item.textContent ?? "")?.queryItems?.count ?? 0
        /// Base link inspector size expanded when query parameters need table space.
        let base = DesignTokens.QuickLook.linkPreferredSize
        let height = queryCount > 0 ? DesignTokens.QuickLook.linkDetailedHeight : base.height
        return CGSize(
            width: min(base.width, maxSize.width),
            height: min(height, maxSize.height)
        )
    }

    /// Displays the host domain (without `www.`) in the footer.
    /// - Parameters:
    ///   - item: Link clipboard item.
    ///   - session: Active Quick Look session.
    func footerMetadata(for item: ClipboardItem, session: QuickLookSession) -> String {
        guard let text = item.textContent, let host = URL(string: text)?.host() else {
            return String(localized: "URL")
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Adds an "Open in Browser" toolbar button when the URL can be launched by macOS.
    /// - Parameter context: Active preview context.
    func makeToolbarAccessory(context: ClipPreviewContext) -> AnyView? {
        guard let urlString = context.item.textContent, let url = URL(string: urlString) else {
            return nil
        }
        return AnyView(
            PreviewToolbarIconButton(
                systemImage: "safari",
                help: "Open in Browser"
            ) {
                NSWorkspace.shared.open(url)
                context.onClose()
            }
        )
    }

    /// Builds the structured link inspector body.
    /// - Parameter context: Active preview context.
    func makeContentView(context: ClipPreviewContext) -> AnyView {
        AnyView(
            LinkClipPreviewBody(
                item: context.item,
                onOpenComplete: context.onClose
            )
        )
    }
}

/// Structured link inspection view showing host, scheme badge, full URL, path, and query parameters.
private struct LinkClipPreviewBody: View {
    /// Link clipboard item.
    let item: ClipboardItem
    /// Invoked after opening the link in the default browser.
    let onOpenComplete: () -> Void
    /// Brief feedback flag after copying the raw URL string.
    @State private var didCopyURL = false

    var body: some View {
        /// Raw URL string stored on the clip.
        let urlString = item.textContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        /// Parsed URL structure, if syntactically valid.
        let url = URL(string: urlString)
        /// Parsed URL components exposing scheme, host, path, query items, and fragment.
        let components = URLComponents(string: urlString)
        /// Display host or raw URL fallback.
        let domain = url?.host() ?? urlString
        /// Uppercased scheme badge (e.g. `HTTPS`).
        let scheme = url?.scheme?.uppercased()
        /// Non-empty query items decoded from the URL.
        let queryItems = components?.queryItems ?? []
        /// Path component shown when more specific than `/`.
        let path = components?.path ?? ""
        /// Optional anchor fragment after `#`.
        let fragment = components?.fragment

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header card with domain, scheme indicator, and quick actions.
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(DesignTokens.typeTint(for: .url).opacity(0.20))
                            .frame(width: 48, height: 48)
                        Image(systemName: scheme == "HTTPS" ? "lock.fill" : "globe")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(DesignTokens.typeTint(for: .url))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(verbatim: domain)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if let scheme {
                                Text(verbatim: scheme)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(DesignTokens.typeTint(for: .url))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        DesignTokens.typeTint(for: .url).opacity(0.16),
                                        in: Capsule()
                                    )
                            }
                        }

                        if !path.isEmpty, path != "/" {
                            Text(verbatim: path)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 4)
                }

                // Full selectable address box.
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: urlString)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.92))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 8) {
                        if let url {
                            Button {
                                NSWorkspace.shared.open(url)
                                onOpenComplete()
                            } label: {
                                Label("Open in Browser", systemImage: "arrow.up.right.square")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .background(DesignTokens.typeTint(for: .url).opacity(0.22), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .foregroundStyle(.primary)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            QuickLookClipboardHelper.copyText(urlString)
                            didCopyURL = true
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(1200))
                                didCopyURL = false
                            }
                        } label: {
                            Label(didCopyURL ? "Copied" : "Copy URL", systemImage: didCopyURL ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .foregroundStyle(didCopyURL ? DesignTokens.Brand.darkModeAccent : .secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                if let fragment, !fragment.isEmpty {
                    metadataRow(title: "Fragment", value: "#\(fragment)")
                }

                // Parsed query string parameters table when present.
                if !queryItems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Query Parameters")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)

                        VStack(spacing: 4) {
                            ForEach(Array(queryItems.enumerated()), id: \.offset) { _, queryItem in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(verbatim: queryItem.name)
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(DesignTokens.typeTint(for: .url))
                                        .frame(minWidth: 84, alignment: .leading)

                                    Text(verbatim: queryItem.value ?? "")
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.primary.opacity(0.88))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Renders a single labeled metadata row inside the link inspector.
    /// - Parameters:
    ///   - title: Localized field title.
    ///   - value: Selectable monospaced value string.
    private func metadataRow(title: LocalizedStringKey, value: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.9))
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
