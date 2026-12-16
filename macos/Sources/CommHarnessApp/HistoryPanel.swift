import AppKit
import SwiftUI
import CommHarnessCore

struct HistoryPanel: View {
    @State private var source = HistorySourceKind.slackExport
    @State private var personal = false
    @State private var visibility = ConversationVisibility.unknown
    @State private var account = ""
    @State private var identity = ""
    @State private var room = ""
    @State private var preview: HistoryImportPreview?
    @State private var status = ""
    @State private var query = ""
    @State private var profile: StyleProfilePreview?
    @State private var pairs: [RetrievedStylePair] = []
    @State private var busy = false
    @State private var deleting = false
    private var scope: AccountIsolationScope { personal ? .personal : .work }
    private var key: String { "\(source.rawValue)/\(scope.rawValue)/\(account.trimmingCharacters(in: .whitespaces))" }
    private var needsRoom: Bool { source == .slackExport || source == .whatsappTxt }
    private var valid: Bool { !account.trimmingCharacters(in: .whitespaces).isEmpty }
    private func clear() {
        preview = nil
        profile = nil
        pairs = []
        status = ""
    }

    private func choose() {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        clear()
        let me = identity.trimmingCharacters(in: .whitespaces)
        let who = ConfirmedSelfIdentity(source: source, accountId: key, scope: scope,
            selfUserIds: [me], selfLabels: [me], selfEmails: [me])
        busy = true
        Task { @MainActor [room, source, visibility] in
            defer { busy = false }
            do {
                preview = try await Task.detached {
                    let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
                    guard bytes <= HistoryImportAdapters.maxImportBytes else { throw CocoaError(.fileReadTooLarge) }
                    let data = try Data(contentsOf: url)
                    switch source {
                    case .slackExport:
                        return try HistoryImportAdapters.parseSlackExportJSON(data: data, channelId: room, channelName: room, visibility: visibility, userMap: [:], identity: who)
                    case .telegramJson:
                        return try HistoryImportAdapters.parseTelegramExportJSON(data: data, identity: who, defaultVisibility: visibility)
                    case .whatsappTxt:
                        return try HistoryImportAdapters.parseWhatsAppExportTXT(text: String(decoding: data, as: UTF8.self), conversationId: room, conversationTitle: room, visibility: visibility, identity: who)
                    case .gmailMbox:
                        return try HistoryImportAdapters.parseGmailMbox(text: String(decoding: data, as: UTF8.self), identity: who)
                    default: throw CocoaError(.fileReadUnsupportedScheme)
                    }
                }.value
            } catch { status = "Could not read this export. Check the format, identity and 50 MB limit." }
        }
    }

    private func search() {
        do {
            let store = try LocalHistoryStore()
            profile = store.styleProfilePreview(accountId: key, scope: scope, conversationId: room, conversationTitle: room, visibility: visibility)
            pairs = store.retrieveStylePairs(accountId: key, scope: scope, conversationId: room, visibility: visibility, queryIncoming: query)
        } catch { status = "Local history unavailable." }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Writing memory").font(.title.bold())
                Text("Only import conversations you can use. The local archive includes incoming messages. Its encryption key is stored on this Mac alongside the archive.").foregroundStyle(.secondary)
                Group {
                    Picker("Source", selection: $source) {
                        Text("Slack JSON").tag(HistorySourceKind.slackExport)
                        Text("WhatsApp TXT").tag(HistorySourceKind.whatsappTxt)
                        Text("Telegram JSON").tag(HistorySourceKind.telegramJson)
                        Text("Gmail MBOX").tag(HistorySourceKind.gmailMbox)
                    }
                    Toggle("Personal account", isOn: $personal)
                    TextField("Account or workspace ID", text: $account)
                    TextField("Your user ID, WhatsApp display name or Gmail address", text: $identity)
                    TextField("Unique conversation ID", text: $room)
                    Picker("Audience", selection: $visibility) {
                        ForEach([ConversationVisibility.unknown,.privateDM,.internalGroup,.externalGroup,.emailDirect,.emailGroup],id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }.disabled(preview != nil)
                .onChange(of: [key, identity, room, visibility.rawValue]) { clear() }
                if let preview {
                    let samples = preview.messages.filter { $0.isEligibleStyleSample && $0.direction == .outgoing }
                    Text("\(preview.messages.count) messages · \(samples.count) eligible examples of your writing")
                    ForEach(Array(samples.prefix(3))) { Text(String($0.text.prefix(120))).lineLimit(2) }
                    HStack {
                        Button("Save locally") {
                            do {
                                let result = try LocalHistoryStore().commit(preview: preview)
                                self.preview = nil
                                status = "\(result.inserted) added · \(result.duplicatesSkipped) duplicates"
                            } catch { status = "Save failed. Check local storage." }
                        }.disabled(samples.isEmpty)
                        Button("Cancel") { clear() }
                    }
                } else {
                    Button("Preview export…", action: choose)
                        .disabled(!valid || identity.trimmingCharacters(in: .whitespaces).isEmpty || (needsRoom && room.isEmpty))
                    Divider()
                    Button("List saved conversations") {
                        do {
                            let messages = try LocalHistoryStore().allMessages(accountId: key)
                            status = Set(messages.map { $0.conversationId + " · " + $0.visibility.rawValue }).sorted().joined(separator: "\n")
                            if messages.isEmpty { status = "No saved conversations." }
                        } catch { status = "Could not open history." }
                    }.disabled(!valid)
                    TextField("Incoming question to match", text: $query)
                    HStack {
                        Button("Find my examples", action: search)
                        Button("Delete conversation…", role: .destructive) { deleting = true }
                    }.disabled(!valid || room.isEmpty)
                    .confirmationDialog("Delete this conversation from local history?", isPresented: $deleting) {
                        Button("Delete",role: .destructive) {
                            do {
                                let count = try LocalHistoryStore().deleteConversation(accountId: key, conversationId: room)
                                clear()
                                status = "\(count) messages removed."
                            } catch { status = "Deletion failed." }
                        }
                    }
                    if let profile {
                        Text("\(profile.sampleCount) samples · \(profile.confidence) confidence · \(profile.dominantLanguage) · \(profile.avgCharLength) characters on average")
                        Text(profile.traits.joined(separator: " · "))
                        ForEach(pairs, id: \.messageId) { pair in
                            HStack {
                                Text(pair.myResponse).textSelection(.enabled)
                                Spacer()
                                Button("Pin") { feedback(pair.messageId, true) }
                                Button("Exclude") { feedback(pair.messageId, false) }
                            }
                        }
                    }
                }
                if busy { ProgressView() }
                Text(status).textSelection(.enabled)
            }.textFieldStyle(.roundedBorder).padding(24).disabled(busy)
        }
    }
    private func feedback(_ id: String, _ pin: Bool) {
        do {
            let store = try LocalHistoryStore()
            if pin { try store.setPinned(messageId: id, pinned: true) }
            else { try store.setRejected(messageId: id, rejected: true) }
            search()
        } catch { status = "Unable to update example." }
    }
}
