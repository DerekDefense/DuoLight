import SwiftUI

/// DuoLight's own licence, and those of everything in the app that others made, in their own words.
struct LicencesView: View {
    struct Part: Identifiable { let name, terms, file: String; var id: String { name } }
    static let parts = [
        Part(name: "DuoLight", terms: "GPL version 3, © 2026 the DuoLight contributors", file: "Licence-GPL"),
        Part(name: "moonlight-common-c", terms: "GPL version 3, © the Moonlight contributors. Changed for DuoLight in December 2026", file: "Licence-GPL"),
        Part(name: "ENet", terms: "MIT, © Lee Salzman", file: "Licence-ENet"),
        Part(name: "nanors", terms: "MIT, © Joseph Calderon", file: "Licence-nanors"),
        Part(name: "PyroWave", terms: "MIT, © Hans-Kristian Arntzen", file: "Licence-PyroWave"),
        Part(name: "OpenSSL", terms: "Apache 2.0, © The OpenSSL Project Authors", file: "Licence-OpenSSL"),
        Part(name: "Opus", terms: "BSD, © Xiph.Org and others", file: "Licence-Opus"),
        Part(name: "Expat", terms: "MIT, © Thai Open Source Software Center Ltd, Clark Cooper and the Expat maintainers", file: "Licence-Expat"),
    ]

    var body: some View {
        List(Self.parts) { part in
            NavigationLink {
                ScrollView { Text(Self.text(part.file)).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                    .navigationTitle(part.name)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(part.name)
                    Text(part.terms).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Licences")
    }

    static func text(_ file: String) -> String {
        Bundle.main.url(forResource: file, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "The text is in the source code: github.com/DerekDefense/DuoLight"
    }
}
