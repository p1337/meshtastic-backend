import Foundation
import SwiftUI

struct ChangelogView: View {
    private static let renderedChangelog: AttributedString = {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return AttributedString("Das Changelog ist in diesem Build nicht verfügbar.")
        }
        return (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }()

    var body: some View {
        ScrollView {
            Text(Self.renderedChangelog)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .textSelection(.enabled)
        }
        .background(Color.black)
        .navigationTitle("Changelog")
        .navigationBarTitleDisplayMode(.inline)
    }
}
