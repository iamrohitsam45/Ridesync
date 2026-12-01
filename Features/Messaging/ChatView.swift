import SwiftUI
import Observation
import RideSyncKit

@MainActor
@Observable
final class ChatViewModel {
    private(set) var messages: [ChatMessage] = []
    private(set) var pending: [ChatMessage] = []   // optimistic, not yet confirmed
    private(set) var counterpartTyping = false
    var draft = ""
    var errorMessage: String?
    private(set) var visibleCount = 30

    let rideId: String
    let currentUserId: String
    private let repository: MessagingRepository
    private var tasks: [Task<Void, Never>] = []
    private var typingResetTask: Task<Void, Never>?

    init(rideId: String, currentUserId: String, repository: MessagingRepository) {
        self.rideId = rideId
        self.currentUserId = currentUserId
        self.repository = repository
    }

    /// Confirmed + optimistic messages, oldest first, paginated.
    var displayed: [ChatMessage] {
        let confirmedIds = Set(messages.map(\.id))
        let all = messages + pending.filter { !confirmedIds.contains($0.id) }
        return Array(all.sorted { $0.sentAt < $1.sentAt }.suffix(visibleCount))
    }

    var canLoadMore: Bool { messages.count + pending.count > visibleCount }
    var unreadCount: Int { messages.filter { $0.senderId != currentUserId && $0.delivery != .read }.count }

    func start() {
        guard tasks.isEmpty else { return }
        let messageStream = repository.messages(rideId: rideId)
        let typingStream = repository.counterpartTyping(rideId: rideId)
        tasks.append(Task { [weak self] in
            for await list in messageStream {
                guard let self else { return }
                self.messages = list
                let confirmed = Set(list.map(\.id))
                self.pending.removeAll { confirmed.contains($0.id) && $0.delivery != .failed }
                await self.markVisibleAsRead()
            }
        })
        tasks.append(Task { [weak self] in
            for await typing in typingStream { self?.counterpartTyping = typing }
        })
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        Task { [repository, rideId] in await repository.setTyping(rideId: rideId, isTyping: false) }
    }

    func loadMore() { visibleCount += 30 }

    func send(_ text: String? = nil) async {
        let body = text ?? draft
        let clean: String
        do { clean = try Validator.chatMessage(body) } catch {
            errorMessage = (error as? ValidationError)?.description
            return
        }
        if text == nil { draft = "" }
        let message = ChatMessage(rideId: rideId, senderId: currentUserId, text: clean, sentAt: Date(), delivery: .sending)
        pending.append(message) // optimistic UI
        await deliver(message)
    }

    func retry(_ message: ChatMessage) async {
        guard let index = pending.firstIndex(where: { $0.id == message.id }) else { return }
        pending[index].delivery = .sending
        await deliver(pending[index])
    }

    private func deliver(_ message: ChatMessage) async {
        do {
            try await repository.send(rideId: rideId, text: message.text, clientId: message.id) // clientId = idempotency key
            if let index = pending.firstIndex(where: { $0.id == message.id }) { pending[index].delivery = .sent }
        } catch {
            if let index = pending.firstIndex(where: { $0.id == message.id }) { pending[index].delivery = .failed }
            errorMessage = AppError.from(error).errorDescription
        }
    }

    func userIsTyping() {
        typingResetTask?.cancel()
        let repository = self.repository, rideId = self.rideId
        Task { await repository.setTyping(rideId: rideId, isTyping: true) }
        typingResetTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            await repository.setTyping(rideId: rideId, isTyping: false)
        }
    }

    private func markVisibleAsRead() async {
        let unread = messages.filter { $0.senderId != currentUserId && $0.delivery != .read }.map(\.id)
        guard !unread.isEmpty else { return }
        try? await repository.markRead(rideId: rideId, messageIds: unread)
    }
}

struct ChatView: View {
    @Environment(DependencyContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let rideId: String
    let currentUserId: String
    let counterpartName: String
    @State private var model: ChatViewModel?

    var body: some View {
        NavigationStack {
            Group {
                if let model { ChatContent(model: model) } else { ProgressView() }
            }
            .navigationTitle(counterpartName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onAppear {
            if model == nil {
                let m = ChatViewModel(rideId: rideId, currentUserId: currentUserId, repository: container.messaging)
                model = m
                m.start()
            }
        }
        .onDisappear { model?.stop() }
    }
}

private struct ChatContent: View {
    @Bindable var model: ChatViewModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: RS.Spacing.xs) {
                        if model.canLoadMore {
                            Button("Load earlier messages") { model.loadMore() }.font(.caption)
                        }
                        if model.displayed.isEmpty {
                            EmptyStateView(systemImage: "bubble.left.and.bubble.right", title: "No messages yet",
                                           message: "Messages are only visible to you and your driver during this ride.")
                        }
                        ForEach(model.displayed) { message in
                            bubble(message).id(message.id)
                        }
                        if model.counterpartTyping {
                            HStack { Text("typing…").font(.caption).italic().foregroundStyle(RS.Colors.textSecondary); Spacer() }
                                .padding(.horizontal).id("typing")
                        }
                    }
                    .padding(.vertical)
                }
                .onChange(of: model.displayed.count) { _, _ in
                    if let last = model.displayed.last?.id { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(DemoFixtures.quickReplies, id: \.self) { reply in
                        Button(reply) { Task { await model.send(reply) } }
                            .font(.caption).buttonStyle(.bordered).clipShape(Capsule())
                    }
                }
                .padding(.horizontal)
            }
            .padding(.vertical, 6)

            HStack(spacing: RS.Spacing.xs) {
                TextField("Message", text: $model.draft, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(10)
                    .background(RS.Colors.surface, in: RoundedRectangle(cornerRadius: RS.Radius.md))
                    .onChange(of: model.draft) { _, _ in model.userIsTyping() }
                    .accessibilityIdentifier("chatInput")
                Button { Task { await model.send() } } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                }
                .disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send message")
                .accessibilityIdentifier("chatSend")
            }
            .padding()
            .background(.bar)
        }
        .background(RS.Colors.background)
    }

    private func bubble(_ message: ChatMessage) -> some View {
        let mine = message.senderId == model.currentUserId
        return HStack {
            if mine { Spacer(minLength: 48) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                Text(message.text)
                    .padding(10)
                    .background(mine ? RS.Colors.primary : RS.Colors.surface, in: RoundedRectangle(cornerRadius: RS.Radius.md))
                    .foregroundStyle(mine ? .white : RS.Colors.textPrimary)
                HStack(spacing: 4) {
                    Text(Formatters.time.string(from: message.sentAt))
                    if mine { deliveryIcon(message) }
                }
                .font(.caption2).foregroundStyle(RS.Colors.textSecondary)
            }
            if !mine { Spacer(minLength: 48) }
        }
        .padding(.horizontal)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mine ? "You" : "Driver"): \(message.text)")
    }

    @ViewBuilder
    private func deliveryIcon(_ message: ChatMessage) -> some View {
        switch message.delivery {
        case .sending: Image(systemName: "clock")
        case .sent: Image(systemName: "checkmark")
        case .read: Image(systemName: "checkmark.circle.fill").foregroundStyle(RS.Colors.primary)
        case .failed:
            Button { Task { await model.retry(message) } } label: {
                Label("Retry", systemImage: "exclamationmark.arrow.circlepath").foregroundStyle(RS.Colors.error)
            }
        }
    }
}
