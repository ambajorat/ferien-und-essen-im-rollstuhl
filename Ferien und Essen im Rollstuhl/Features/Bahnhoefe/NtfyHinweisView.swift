//
//  NtfyHinweisView.swift
//  Barrierefrei unterwegs
//
//  Einmalige Einrichtung der Push-Benachrichtigungen über ntfy.
//  Bewusst ohne eigenes Push-Backend: anonym, kein Konto, kein Tracking.
//

import SwiftUI

struct NtfyHinweisView: View {
    @Environment(\.dismiss) private var dismiss
    private let merkliste = AufzugMerkliste.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Damit Störungsmeldungen als Push-Nachricht ankommen, "
                         + "nutzt die App den freien Dienst ntfy – anonym und ohne Konto.")
                }

                Section("Einrichtung (einmalig)") {
                    Label {
                        VStack(alignment: .leading) {
                            Text("1. ntfy-App laden")
                            Link("ntfy im App Store öffnen",
                                 destination: URL(string: "https://apps.apple.com/app/ntfy/id1625396347")!)
                                .font(.caption)
                        }
                    } icon: { Image(systemName: "arrow.down.app") }

                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("2. Dein privates Thema abonnieren")
                            Text(merkliste.ntfyTopic)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                            HStack {
                                Button("Kopieren") {
                                    UIPasteboard.general.string = merkliste.ntfyTopic
                                }
                                .font(.caption)
                                Link("In ntfy öffnen", destination: merkliste.ntfyTopicURL)
                                    .font(.caption)
                            }
                            .tint(Theme.akzent)
                        }
                    } icon: { Image(systemName: "bell.badge") }

                    Label {
                        Text("3. In der Merkliste die Glocke bei Bahnhöfen oder "
                             + "Aufzügen aktivieren – fertig.")
                    } icon: { Image(systemName: "checkmark.circle") }
                }

                Section {
                    Text("Das Thema ist ein Zufallscode, der nur auf diesem Gerät "
                         + "gespeichert ist. Es lässt sich nicht auf dich zurückführen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Benachrichtigungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

#Preview {
    NtfyHinweisView()
        .preferredColorScheme(.dark)
        .tint(Theme.akzent)
}
