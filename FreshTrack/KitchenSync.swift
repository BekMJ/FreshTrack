import CloudKit
import Observation
import SwiftData
import UIKit

/// Keeps the food list in iCloud and shares it between people with different Apple IDs.
///
/// Everything lives in one CloudKit zone called "Kitchen":
/// - On your own, it's a zone in *your* private iCloud database (a backup that also syncs your devices).
/// - When you invite someone, the whole zone is shared with them (a zone-wide CKShare).
/// - When you accept someone's invite, the app switches to *their* zone in your shared database,
///   and merges the food you already had into it.
///
/// Local SwiftData stays the source the UI reads from; CKSyncEngine handles sending,
/// fetching, retries, offline edits and push-triggered updates.
@MainActor
@Observable
final class KitchenSync {
    static let shared = KitchenSync()

    enum Mode: Equatable {
        case own
        case joined(CKRecordZone.ID)
    }

    enum Status: Equatable {
        case starting
        case noAccount
        case ready
        case failed(String)
    }

    static let containerID = "iCloud.com.personal.FreshTrack"
    static let recordType = "FoodItem"
    static let ownZoneID = CKRecordZone.ID(zoneName: "Kitchen", ownerName: CKCurrentUserDefaultName)

    private(set) var status: Status = .starting
    private(set) var mode: Mode = .own
    private(set) var lastSynced: Date? = UserDefaults.standard.object(forKey: Key.lastSynced) as? Date
    /// Other people in your kitchen (when you're the owner).
    private(set) var memberCount = 0
    /// Whose kitchen you joined (when you're a member).
    private(set) var ownerName: String? = UserDefaults.standard.string(forKey: Key.ownerName)
    private(set) var isWorking = false
    var lastError: String?

    @ObservationIgnored let container = CKContainer(identifier: containerID)
    @ObservationIgnored private var engine: CKSyncEngine?
    @ObservationIgnored private lazy var sharingDelegate = SharingDelegate(sync: self)

    private enum Key {
        static let joinedZone = "sync.joinedZone"       // [zoneName, ownerName]
        static let ownerName = "sync.joinedOwnerName"
        static let lastSynced = "sync.lastSynced"
        static let ownZoneSaved = "sync.ownZoneSaved"
        static let privateState = "sync.state.private"
        static let sharedState = "sync.state.shared"
    }

    private init() {}

    private var context: ModelContext { Store.container.mainContext }

    private var zoneID: CKRecordZone.ID {
        switch mode {
        case .own: Self.ownZoneID
        case .joined(let zone): zone
        }
    }

    private var stateKey: String { mode == .own ? Key.privateState : Key.sharedState }

    /// Food already on this phone is uploaded once per kitchen (that's the merge).
    private var uploadedKey: String {
        switch mode {
        case .own: "sync.uploaded.own"
        case .joined(let zone): "sync.uploaded.\(zone.ownerName).\(zone.zoneName)"
        }
    }

    // MARK: - Lifecycle

    func start() {
        guard engine == nil else { return }
        mode = Self.savedMode()
        Task { await startEngine() }
    }

    /// Pull the latest from iCloud (app opened, or a push arrived).
    func fetchNow() async {
        guard let engine else { return }
        do {
            try await engine.fetchChanges()
        } catch {
            note(error)
        }
    }

    private func startEngine() async {
        guard engine == nil else { return }
        do {
            guard try await container.accountStatus() == .available else {
                status = .noAccount
                return
            }
        } catch {
            status = .failed(error.localizedDescription)
            return
        }

        let database = mode == .own ? container.privateCloudDatabase : container.sharedCloudDatabase
        let configuration = CKSyncEngine.Configuration(database: database,
                                                       stateSerialization: loadState(),
                                                       delegate: self)
        let engine = CKSyncEngine(configuration)
        self.engine = engine
        status = .ready

        if mode == .own && !UserDefaults.standard.bool(forKey: Key.ownZoneSaved) {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.ownZoneID))])
        }
        if !UserDefaults.standard.bool(forKey: uploadedKey) {
            queueAllItems()
            UserDefaults.standard.set(true, forKey: uploadedKey)
        }
        await fetchNow()
        await refreshShareInfo()
    }

    // MARK: - Local changes → iCloud

    /// Call after saving a new or edited item.
    func changed(_ item: FoodItem) {
        engine?.state.add(pendingRecordZoneChanges: [.saveRecord(recordID(for: item.uid))])
    }

    /// Call after deleting an item (pass its uid, read before deleting).
    func deleted(_ uid: UUID) {
        engine?.state.add(pendingRecordZoneChanges: [.deleteRecord(recordID(for: uid))])
    }

    private func queueAllItems() {
        let items = (try? context.fetch(FetchDescriptor<FoodItem>())) ?? []
        engine?.state.add(pendingRecordZoneChanges: items.map { .saveRecord(recordID(for: $0.uid)) })
    }

    private func recordID(for uid: UUID) -> CKRecord.ID {
        CKRecord.ID(recordName: uid.uuidString, zoneID: zoneID)
    }

    // MARK: - Sharing

    /// Opens Apple's sharing sheet: invite people, see who's in, stop sharing, or leave.
    func presentSharing() async {
        guard status == .ready else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let share = try await kitchenShare()
            let controller = UICloudSharingController(share: share, container: container)
            controller.availablePermissions = [.allowReadWrite, .allowPrivate]
            controller.delegate = sharingDelegate
            Self.topViewController()?.present(controller, animated: true)
        } catch {
            note(error)
        }
    }

    /// Someone tapped an invite link and iOS handed it to us.
    func accept(_ metadata: CKShare.Metadata) async {
        guard metadata.participantRole != .owner else { return } // your own link
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await container.accept(metadata)
        } catch {
            note(error)
            return
        }
        let name = metadata.ownerIdentity.nameComponents?.formatted(.name(style: .short))
        UserDefaults.standard.set(name, forKey: Key.ownerName)
        ownerName = name
        await switchMode(to: .joined(metadata.share.recordID.zoneID))
    }

    fileprivate func sharingChanged(stopped: Bool) {
        Task {
            if stopped, case .joined = mode {
                await switchMode(to: .own) // you left their kitchen
            } else {
                await refreshShareInfo()
            }
        }
    }

    private func kitchenShare() async throws -> CKShare {
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)
        switch mode {
        case .joined:
            guard let share = try await container.sharedCloudDatabase.record(for: shareID) as? CKShare
            else { throw CKError(.unknownItem) }
            return share
        case .own:
            let database = container.privateCloudDatabase
            _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: Self.ownZoneID)], deleting: [])
            UserDefaults.standard.set(true, forKey: Key.ownZoneSaved)
            if let existing = try? await database.record(for: shareID) as? CKShare {
                return existing
            }
            let share = CKShare(recordZoneID: Self.ownZoneID)
            share[CKShare.SystemFieldKey.title] = "Our kitchen" as CKRecordValue
            share.publicPermission = .none
            let (saved, _) = try await database.modifyRecords(saving: [share], deleting: [])
            guard let result = saved[share.recordID], let savedShare = try result.get() as? CKShare
            else { throw CKError(.internalError) }
            return savedShare
        }
    }

    private func refreshShareInfo() async {
        guard status == .ready else { return }
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)
        let database = mode == .own ? container.privateCloudDatabase : container.sharedCloudDatabase
        guard let share = try? await database.record(for: shareID) as? CKShare else {
            memberCount = 0
            return
        }
        memberCount = share.participants.filter { $0.role != .owner && $0.acceptanceStatus != .removed }.count
        if case .joined = mode, let name = share.owner.userIdentity.nameComponents?.formatted(.name(style: .short)) {
            ownerName = name
            UserDefaults.standard.set(name, forKey: Key.ownerName)
        }
    }

    /// Switch between your own kitchen and someone else's. Local food is kept and merged in.
    private func switchMode(to newMode: Mode) async {
        if let engine { await engine.cancelOperations() }
        engine = nil

        switch newMode {
        case .own:
            UserDefaults.standard.removeObject(forKey: Key.joinedZone)
            UserDefaults.standard.removeObject(forKey: Key.ownerName)
            UserDefaults.standard.set(false, forKey: "sync.uploaded.own")
            ownerName = nil
        case .joined(let zone):
            UserDefaults.standard.set([zone.zoneName, zone.ownerName], forKey: Key.joinedZone)
            UserDefaults.standard.removeObject(forKey: Key.sharedState)
        }
        mode = newMode
        memberCount = 0

        // Version info belongs to the old zone; drop it so items upload fresh.
        for item in (try? context.fetch(FetchDescriptor<FoodItem>())) ?? [] {
            item.ckSystemFields = nil
        }
        try? context.save()
        await startEngine()
    }

    private static func savedMode() -> Mode {
        if let parts = UserDefaults.standard.stringArray(forKey: Key.joinedZone), parts.count == 2 {
            return .joined(CKRecordZone.ID(zoneName: parts[0], ownerName: parts[1]))
        }
        return .own
    }

    // MARK: - Helpers

    private func loadState() -> CKSyncEngine.State.Serialization? {
        guard let data = UserDefaults.standard.data(forKey: stateKey) else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private func saveState(_ state: CKSyncEngine.State.Serialization) {
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: stateKey)
        }
    }

    private func item(for recordID: CKRecord.ID) -> FoodItem? {
        guard let uid = UUID(uuidString: recordID.recordName) else { return nil }
        let descriptor = FetchDescriptor<FoodItem>(predicate: #Predicate { $0.uid == uid })
        return try? context.fetch(descriptor).first
    }

    private func record(for recordID: CKRecord.ID) -> CKRecord? {
        guard let item = item(for: recordID) else { return nil }
        let record: CKRecord
        if let data = item.ckSystemFields, let saved = Self.decodeSystemFields(data), saved.recordID == recordID {
            record = saved
        } else {
            record = CKRecord(recordType: Self.recordType, recordID: recordID)
        }
        record["name"] = item.name as CKRecordValue
        record["location"] = item.locationRaw as CKRecordValue
        record["quantity"] = item.quantity as CKRecordValue
        record["expiresOn"] = item.expiresOn as CKRecordValue
        record["addedOn"] = item.addedOn as CKRecordValue
        record["notes"] = item.notes as CKRecordValue
        return record
    }

    private func apply(_ record: CKRecord) {
        guard let uid = UUID(uuidString: record.recordID.recordName) else { return }
        let target: FoodItem
        if let existing = item(for: record.recordID) {
            target = existing
        } else {
            target = FoodItem(name: "", location: .fridge, quantity: 1, expiresOn: .now)
            target.uid = uid
            context.insert(target)
        }
        if let v = record["name"] as? String { target.name = v }
        if let v = record["location"] as? String { target.locationRaw = v }
        if let v = record["quantity"] as? Int { target.quantity = v }
        if let v = record["expiresOn"] as? Date { target.expiresOn = v }
        if let v = record["addedOn"] as? Date { target.addedOn = v }
        if let v = record["notes"] as? String { target.notes = v }
        target.ckSystemFields = Self.encodeSystemFields(record)
    }

    private func note(_ error: Error) {
        lastError = (error as? CKError)?.localizedDescription ?? error.localizedDescription
    }

    private func markSynced() {
        lastSynced = .now
        UserDefaults.standard.set(lastSynced, forKey: Key.lastSynced)
    }

    private static func encodeSystemFields(_ record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    private static func decodeSystemFields(_ data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

// MARK: - CKSyncEngine

extension KitchenSync: CKSyncEngineDelegate {
    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard syncEngine === engine else { return } // an engine we already replaced

        switch event {
        case .stateUpdate(let update):
            saveState(update.stateSerialization)

        case .accountChange(let change):
            switch change.changeType {
            case .signIn:
                queueAllItems()
            case .signOut, .switchAccounts:
                // Keep the food on the phone; just stop syncing with the old account.
                UserDefaults.standard.removeObject(forKey: Key.privateState)
                UserDefaults.standard.removeObject(forKey: Key.sharedState)
                UserDefaults.standard.removeObject(forKey: Key.ownZoneSaved)
                engine = nil
                status = .noAccount
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions where deletion.zoneID == zoneID {
                if case .joined = mode {
                    await switchMode(to: .own) // the owner stopped sharing or removed you
                    return
                } else {
                    // Your own zone was wiped (e.g. iCloud data reset): recreate it and re-upload.
                    UserDefaults.standard.set(false, forKey: Key.ownZoneSaved)
                    syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.ownZoneID))])
                    for item in (try? context.fetch(FetchDescriptor<FoodItem>())) ?? [] { item.ckSystemFields = nil }
                    queueAllItems()
                }
            }

        case .fetchedRecordZoneChanges(let changes):
            for modification in changes.modifications
            where modification.record.recordType == Self.recordType && modification.record.recordID.zoneID == zoneID {
                apply(modification.record)
            }
            for deletion in changes.deletions where deletion.recordType == Self.recordType {
                if let item = item(for: deletion.recordID) { context.delete(item) }
            }
            if !changes.modifications.isEmpty || !changes.deletions.isEmpty {
                try? context.save()
                Reminders.refresh(context)
            }

        case .sentDatabaseChanges(let sent):
            if sent.savedZones.contains(where: { $0.zoneID == Self.ownZoneID }) {
                UserDefaults.standard.set(true, forKey: Key.ownZoneSaved)
            }

        case .sentRecordZoneChanges(let sent):
            for record in sent.savedRecords {
                item(for: record.recordID)?.ckSystemFields = Self.encodeSystemFields(record)
            }
            for failure in sent.failedRecordSaves {
                handleFailedSave(failure.record.recordID, error: failure.error, syncEngine: syncEngine)
                if case .joined = mode, failure.error.code == .zoneNotFound {
                    await switchMode(to: .own)
                    return
                }
            }
            try? context.save()

        case .didFetchChanges, .didSendChanges:
            markSynced()

        default:
            break
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                   syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        // Build the records here on the main actor; CloudKit asks for them from a background thread.
        var records: [CKRecord.ID: CKRecord] = [:]
        var gone: [CKSyncEngine.PendingRecordZoneChange] = []
        for change in pending {
            guard case .saveRecord(let recordID) = change else { continue }
            if let record = record(for: recordID) {
                records[recordID] = record
            } else {
                gone.append(change) // deleted locally before it was sent
            }
        }
        if !gone.isEmpty { syncEngine.state.remove(pendingRecordZoneChanges: gone) }
        let toSend = pending.filter { !gone.contains($0) }
        guard !toSend.isEmpty else { return nil }
        let provided = records
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: toSend) { provided[$0] }
    }

    private func handleFailedSave(_ recordID: CKRecord.ID, error: CKError, syncEngine: CKSyncEngine) {
        let item = item(for: recordID)
        switch error.code {
        case .serverRecordChanged:
            // Someone else edited it too: adopt the server's version info, resend ours (last edit wins).
            if let server = error.serverRecord { item?.ckSystemFields = Self.encodeSystemFields(server) }
            syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
        case .zoneNotFound:
            if mode == .own {
                UserDefaults.standard.set(false, forKey: Key.ownZoneSaved)
                syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.ownZoneID))])
                item?.ckSystemFields = nil
                syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
            }
        case .unknownItem:
            item?.ckSystemFields = nil
            syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
        case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
             .notAuthenticated, .operationCancelled, .requestRateLimited:
            break // CKSyncEngine retries these itself
        default:
            note(error)
        }
    }
}

// MARK: - Apple's sharing sheet

private final class SharingDelegate: NSObject, UICloudSharingControllerDelegate {
    weak var sync: KitchenSync?

    init(sync: KitchenSync) { self.sync = sync }

    func itemTitle(for csc: UICloudSharingController) -> String? { "Our kitchen" }

    func itemThumbnailData(for csc: UICloudSharingController) -> Data? {
        UIImage(named: "AppIcon")?.pngData()
    }

    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
        MainActor.assumeIsolated { sync?.lastError = error.localizedDescription }
    }

    func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController) {
        MainActor.assumeIsolated { sync?.sharingChanged(stopped: false) }
    }

    func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
        MainActor.assumeIsolated { sync?.sharingChanged(stopped: true) }
    }
}
