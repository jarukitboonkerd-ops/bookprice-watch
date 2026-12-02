import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class TrackerModel: ObservableObject {
    @Published private(set) var state: WishlistState?
    @Published private(set) var checking = false
    @Published private(set) var scanError: String?
    @Published private(set) var notificationStatus: String?
    @Published var link = ""
    @Published var editing = false

    private let store = StateStore.application
    private var lastAttempt: Date?
    private let interval: TimeInterval = 6 * 60 * 60
    private let retryInterval: TimeInterval = 15 * 60

    init() {
        do { state = try store.load() }
        catch { scanError = "เปิดประวัติราคาไม่ได้: \(error.localizedDescription)" }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
        RunLoop.main.add(timer, forMode: .common)
        Task { checkIfDue() }
    }

    func checkIfDue() {
        guard !editing, let state, let lastSuccess = state.checkedAt,
              Date().timeIntervalSince(lastSuccess) >= interval,
              lastAttempt.map({ Date().timeIntervalSince($0) >= retryInterval }) ?? true else { return }
        scan(state.url)
    }

    func clearError() { scanError = nil }

    func scan(_ text: String) {
        guard !checking else { return }
        let url: URL
        do { url = try AmazonWishlist.shareURL(text) }
        catch { scanError = error.localizedDescription; return }
        checking = true
        scanError = nil
        if state?.url == url.absoluteString { lastAttempt = Date() }
        Task {
            defer { checking = false }
            do {
                let snapshot = try await Task.detached(priority: .utility) { try AmazonWishlist.fetch(url) }.value
                let startingState = state.flatMap { $0.url == url.absoluteString ? $0 : nil }
                var updated = startingState ?? WishlistState(url: url.absoluteString)
                let drops = updated.apply(snapshot.books, at: Date())
                try store.save(updated)
                state = updated
                editing = false
                for drop in drops { await deliver(drop) }
            } catch {
                scanError = error.localizedDescription
            }
        }
    }

    func testNotification() {
        notificationStatus = "กำลังส่งการแจ้งเตือนทดสอบ…"
        Task {
            let notification = UNMutableNotificationContent()
            notification.title = "แจ้งเตือนทดสอบ"
            notification.body = "เมื่อราคา Kindle ลดลง คุณจะเห็นแจ้งเตือนแบบนี้"
            notification.sound = .default
            do {
                try await send(notification, id: UUID().uuidString)
                notificationStatus = "ส่งการแจ้งเตือนทดสอบแล้ว"
            } catch { notificationStatus = error.localizedDescription }
        }
    }

    private func deliver(_ drop: PriceDrop) async {
        let notification = UNMutableNotificationContent()
        notification.title = drop.title
        notification.body = "\(drop.previous.label) → \(drop.current.label) · ต่ำสุดที่บันทึก \(drop.lowest.label)"
        notification.sound = .default
        notification.categoryIdentifier = "KINDLE_PRICE_DROP"
        notification.userInfo["url"] = drop.url.absoluteString
        do { try await send(notification, id: drop.id) }
        catch { notificationStatus = error.localizedDescription }
    }

    private func send(_ content: UNMutableNotificationContent, id: String) async throws {
        let center = UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw NotificationError.disabled
        }
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        } catch let error as UNError where error.code == .notificationsNotAllowed {
            throw NotificationError.disabled
        }
    }
}

private enum NotificationError: LocalizedError {
    case disabled
    var errorDescription: String? { "เปิดการแจ้งเตือนของ BookPrice Watch ใน System Settings → Notifications แล้วลองอีกครั้ง" }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let open = UNNotificationAction(identifier: "OPEN_AMAZON", title: "เปิด Amazon", options: [.foreground])
        center.setNotificationCategories([UNNotificationCategory(identifier: "KINDLE_PRICE_DROP", actions: [open],
                                                                  intentIdentifiers: [], options: [])])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler complete: @escaping (UNNotificationPresentationOptions) -> Void) {
        complete([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler complete: @escaping () -> Void) {
        guard [UNNotificationDefaultActionIdentifier, "OPEN_AMAZON"].contains(response.actionIdentifier),
              let link = response.notification.request.content.userInfo["url"] as? String,
              let url = URL(string: link), url.scheme == "https", url.host == "www.amazon.com" else {
            complete()
            return
        }
        DispatchQueue.main.async {
            NSWorkspace.shared.open(url)
            complete()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct KindleWishlistApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = TrackerModel()

    var body: some Scene {
        Window("BookPrice Watch", id: "tracker") {
            TrackerView(model: model)
                .frame(minWidth: 510, idealWidth: 600, minHeight: 540, idealHeight: 610)
        }
        .defaultSize(width: 600, height: 610)

        MenuBarExtra("BookPrice Watch", systemImage: "book.closed") {
            TrackerMenu(model: model)
        }
    }
}

private struct TrackerMenu: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: TrackerModel

    var body: some View {
        Button("เปิด BookPrice Watch") {
            openWindow(id: "tracker")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("เช็กตอนนี้") { if let state = model.state { model.scan(state.url) } }
            .disabled(model.state == nil || model.checking)
        Divider()
        Button("ออกจากแอป") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

private struct TrackerView: View {
    @ObservedObject var model: TrackerModel
    @FocusState private var linkFocused: Bool
    private let accent = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.45, green: 0.81, blue: 0.73, alpha: 1)
        }
        return NSColor(srgbRed: 0.08, green: 0.40, blue: 0.34, alpha: 1)
    })

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                Divider()
                if model.state == nil || model.editing {
                    setup
                } else if let state = model.state {
                    tracking(state)
                }
                if model.checking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("กำลังตรวจ Wishlist จาก Amazon…")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                }
                if let error = model.scanError { status(error, icon: "exclamationmark.circle", color: .primary) }
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    Text("การแจ้งเตือน").font(.headline)
                    Button { model.testNotification() } label: {
                        Label("ทดสอบแจ้งเตือน", systemImage: "bell")
                    }
                    if let message = model.notificationStatus {
                        Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Text("แอปเช็กทุก 6 ชั่วโมงขณะที่เปิดอยู่และ Mac ออนไลน์ ปิดหน้าต่างได้โดยแอปยังทำงานจากแถบเมนู")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(30)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(accent)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 15) {
            Image(systemName: "book.closed.fill")
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 48, height: 48)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("BookPrice Watch").font(.system(size: 29, weight: .semibold)).tracking(-0.6)
                Text("แจ้งเตือนเมื่อหนังสือใน Wishlist ของคุณลดราคา")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("ลิงก์ Amazon Wishlist").font(.headline)
            TextField("https://www.amazon.com/hz/wishlist/ls/…", text: $model.link)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .focused($linkFocused)
                .accessibilityLabel("ลิงก์ Amazon Wishlist")
                .onSubmit(start)
            Text("ใน Amazon เปิดลิสต์แล้วเลือก Invite → View only → Copy link")
                .font(.callout).foregroundStyle(.secondary)
            if model.editing {
                Text("แอปเริ่มประวัติราคาของลิสต์ใหม่หลังเช็กสำเร็จ")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 9) {
                Button(action: start) { Label("เริ่มติดตาม", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(model.link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.checking)
                    .keyboardShortcut(.defaultAction)
                if model.editing {
                    Button("ยกเลิก") { model.editing = false; model.clearError() }.disabled(model.checking)
                }
            }
            .padding(.top, 3)
        }
    }

    private func tracking(_ state: WishlistState) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Label("กำลังติดตาม Wishlist", systemImage: "checkmark.circle.fill")
                    .font(.headline).foregroundStyle(accent)
                Spacer(minLength: 10)
                Button("เปลี่ยนลิงก์") {
                    model.link = state.url
                    model.clearError()
                    model.editing = true
                    linkFocused = true
                }
                .disabled(model.checking)
            }
            HStack(spacing: 16) {
                Label("Kindle \(state.activeCount) เล่ม", systemImage: "books.vertical")
                Label("อ่านราคาได้ \(state.pricedCount) เล่ม", systemImage: "tag")
            }
            .font(.callout.weight(.medium))
            if let checked = state.checkedAt {
                Text("เช็กสำเร็จล่าสุด \(checked.formatted(date: .abbreviated, time: .shortened))")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button { model.scan(state.url) } label: {
                Label("เช็กตอนนี้", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.checking)
            if state.activeCount == 0 {
                Text("ยังไม่พบฉบับ Kindle ในลิสต์ เพิ่มหนังสือฉบับ Kindle ใน Amazon แล้วกดเช็กอีกครั้ง")
                    .font(.callout).foregroundStyle(.secondary)
            } else if state.pricedCount < state.activeCount {
                Text("บางเล่มยังไม่มีราคาซื้อ แอปจะลองอ่านใหม่ในรอบถัดไป")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !state.recentDrops.isEmpty {
                Divider().padding(.top, 3)
                Text("ราคาลดล่าสุด").font(.headline)
                ForEach(state.recentDrops) { drop in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Link(drop.title, destination: drop.url).font(.callout.weight(.semibold))
                            Text("\(drop.previous.label) → \(drop.current.label) · ต่ำสุดที่บันทึก \(drop.lowest.label)")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func status(_ message: String, icon: String, color: Color) -> some View {
        Label(message, systemImage: icon)
            .foregroundStyle(color)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func start() {
        guard !model.link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !model.checking else { return }
        linkFocused = false
        model.scan(model.link)
    }
}
