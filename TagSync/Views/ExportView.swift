import SwiftUI

struct ExportView: View {
    let tracks: [Track]
    @ObservedObject private var tagStore = TagStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var exportTaggedOnly = true

    private var taggedCount: Int {
        tracks.filter { tagStore.hasExportableChanges(for: $0) }.count
    }

    private var csvContent: String {
        exportTaggedOnly ? tagStore.exportTaggedCSV(tracks: tracks) : tagStore.exportCSV(tracks: tracks)
    }

    /// Writes the CSV to a temp file and returns its URL so ShareLink sends a real .csv file.
    private var csvFileURL: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tagsync_export.csv")
        try? csvContent.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 32) {
                Spacer()

                Image(systemName: "doc.badge.arrow.up")
                    .font(.system(size: 72))
                    .foregroundColor(.accentColor)

                VStack(spacing: 8) {
                    Text("Export Tags")
                        .font(.title2.bold())
                    Text("\(taggedCount) of \(tracks.count) tracks tagged")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }

                Toggle("Modified tracks only", isOn: $exportTaggedOnly)
                    .padding(.horizontal, 40)

                VStack(spacing: 12) {
                    ShareLink(
                        item: csvFileURL,
                        preview: SharePreview("tagsync_export.csv",
                                              image: Image(systemName: "doc.text"))
                    ) {
                        Label("Share CSV via AirDrop / Files", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                            .padding()
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal)

                    Text("AirDrop the CSV to your Mac, then run the Python script to sync tags into Rekordbox.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                Spacer()
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
