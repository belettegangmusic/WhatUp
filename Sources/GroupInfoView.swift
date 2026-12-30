import SwiftUI
import PhotosUI

struct GroupInfoView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var api = SupabaseClient.shared
    @ObservedObject private var realtime = WhatUpRealtime.shared
    let conversation: ConversationDTO
    /// Appelé après avoir quitté ou supprimé le groupe.
    let gone: () -> Void

    @State private var name: String
    @State private var savedName: String
    @State private var avatarURL: String?
    @State private var members: [MemberDTO] = []
    @State private var photoItem: PhotosPickerItem?
    @State private var showPicker = false
    @State private var uploading = false
    @State private var confirmLeave = false
    @State private var confirmDelete = false
    @State private var error = ""

    init(conversation: ConversationDTO, gone: @escaping () -> Void) {
        self.conversation = conversation
        self.gone = gone
        _name = State(initialValue: conversation.title)
        _savedName = State(initialValue: conversation.title)
        _avatarURL = State(initialValue: conversation.avatarURL)
    }

    private var isAdmin: Bool { conversation.isAdmin == true }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showPicker = true } label: {
                        AvatarView(url: avatarURL, initials: String(savedName.prefix(1)), size: 108)
                            .overlay { if uploading { ProgressView() } }
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "camera.fill")
                                    .font(.footnote)
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
                                    .background(.cyan, in: Circle())
                            }
                    }
                    .buttonStyle(.plain)
                    .disabled(uploading)
                    .accessibilityLabel("Changer la photo du groupe")
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section {
                    TextField("Nom du groupe", text: $name)
                    if trimmed != savedName && !trimmed.isEmpty {
                        Button("Enregistrer le nom") { Task { await rename() } }
                    }
                } footer: {
                    if !error.isEmpty { Text(error).foregroundStyle(.red) }
                }
                Section("Membres (\(members.count))") {
                    NavigationLink {
                        AddMembersView(conversationID: conversation.id, existing: Set(members.map(\.id))) {
                            Task { await load(); realtime.refresh() }
                        }
                    } label: {
                        Label("Ajouter des membres", systemImage: "person.badge.plus")
                    }
                    ForEach(members) { m in
                        HStack {
                            AvatarView(url: m.avatarURL, initials: String(m.displayName.prefix(1)), size: 40)
                            VStack(alignment: .leading) {
                                Text(m.id == api.currentUser?.id ? "\(m.displayName) (toi)" : m.displayName)
                                Text("@\(m.username)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if m.isAdmin { Text("Admin").font(.caption).foregroundStyle(.secondary) }
                        }
                        .swipeActions {
                            if isAdmin && m.id != api.currentUser?.id {
                                Button("Retirer") { Task { await remove(m) } }.tint(.red)
                            }
                        }
                    }
                }
                Section {
                    Button("Quitter le groupe", role: .destructive) { confirmLeave = true }
                    if isAdmin {
                        Button("Supprimer le groupe", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Infos du groupe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Fermer")
                }
            }
            .photosPicker(isPresented: $showPicker, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, _ in Task { await uploadPhoto() } }
            .task { await load() }
            .alert("Quitter ce groupe ?", isPresented: $confirmLeave) {
                Button("Quitter", role: .destructive) { Task { await leave() } }
                Button("Annuler", role: .cancel) {}
            }
            .alert("Supprimer ce groupe ?", isPresented: $confirmDelete) {
                Button("Supprimer pour tous", role: .destructive) { Task { await deleteGroup() } }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Le groupe et ses messages seront supprimés pour tous les membres.")
            }
        }
    }

    private func load() async {
        do { members = try await api.groupMembers(conversationID: conversation.id); error = "" }
        catch { self.error = error.localizedDescription }
    }
    private func rename() async {
        let new = trimmed
        do {
            try await api.updateGroup(conversationID: conversation.id, name: new)
            savedName = new; name = new; error = ""; realtime.refresh()
        } catch { self.error = error.localizedDescription }
    }
    private func uploadPhoto() async {
        guard let item = photoItem else { return }
        uploading = true; defer { uploading = false; photoItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
              let jpeg = image.jpegData(compressionQuality: 0.8) else { return }
        do {
            avatarURL = try await api.updateGroupPhoto(data: jpeg, conversationID: conversation.id)
            error = ""; realtime.refresh()
        } catch { self.error = error.localizedDescription }
    }
    private func remove(_ m: MemberDTO) async {
        do {
            try await api.removeMember(conversationID: conversation.id, userID: m.id)
            await load(); realtime.refresh()
        } catch { self.error = error.localizedDescription }
    }
    private func leave() async {
        guard let uid = api.currentUser?.id else { return }
        do { try await api.removeMember(conversationID: conversation.id, userID: uid); dismiss(); gone() }
        catch { self.error = error.localizedDescription }
    }
    private func deleteGroup() async {
        do { try await api.deleteGroup(conversationID: conversation.id); dismiss(); gone() }
        catch { self.error = error.localizedDescription }
    }
}

struct AddMembersView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var api = SupabaseClient.shared
    let conversationID: String
    let existing: Set<String>
    let done: () -> Void

    @State private var query = ""
    @State private var contacts: [ContactDTO] = []
    @State private var selected: Set<String> = []
    @State private var error = ""

    var body: some View {
        List {
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.footnote) }
            ForEach(contacts.filter { !existing.contains($0.id) }) { c in
                Button {
                    if selected.contains(c.id) { selected.remove(c.id) } else { selected.insert(c.id) }
                } label: {
                    HStack {
                        AvatarView(url: c.avatarURL, initials: String(c.displayName.prefix(1)), size: 40)
                        VStack(alignment: .leading) {
                            Text(c.displayName).foregroundStyle(.primary)
                            Text("@\(c.username)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: selected.contains(c.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(.cyan)
                    }
                }
            }
        }
        .navigationTitle("Ajouter")
        .searchable(text: $query, prompt: "Nom ou @pseudo")
        .task(id: query) {
            do { contacts = try await api.searchContacts(query: query); error = "" }
            catch is CancellationError {}
            catch let e as URLError where e.code == .cancelled {}
            catch { self.error = error.localizedDescription }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Ajouter") { Task { await add() } }.disabled(selected.isEmpty)
            }
        }
    }

    private func add() async {
        do {
            try await api.addMembers(conversationID: conversationID, userIDs: Array(selected))
            done(); dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
