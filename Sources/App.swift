
import SwiftUI
import PhotosUI
import CoreLocation
import AVFoundation
import UserNotifications

@main
struct WhatUpApp: App {
    @StateObject private var api = SupabaseClient.shared
    @StateObject private var realtime = WhatUpRealtime.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ZStack {
                Group {
                    if api.currentUser == nil { LoginView() }
                    else { WhatUpHome() }
                }
            }
            .task {
                NotificationManager.shared.configure()
                if api.currentUser != nil {
                    try? await api.loadProfile()
                    realtime.connect()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, api.currentUser != nil else { return }
                Task {
                    try? await api.refreshIfNeeded()
                    realtime.connect()
                    realtime.refresh()
                }
            }
            .onChange(of: api.currentUser?.id) { _, value in
                if value != nil { realtime.connect() }
                else { realtime.disconnect() }
            }
        }
    }
}

let whatUpBlue = Color(red: 0.21, green: 0.11, blue: 0.98)

struct LoginView: View {
    @ObservedObject private var api = SupabaseClient.shared
    @State private var email = ""
    @State private var password = ""
    @State private var displayName = ""
    @State private var isSignup = false
    @State private var loading = false
    @State private var error = ""

    private let accent = Color(red: 0.02, green: 0.70, blue: 0.82)

    var body: some View {
        NavigationStack {
            ZStack {
                Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
                Circle()
                    .fill(accent.opacity(0.10))
                    .frame(width: 290, height: 290)
                    .blur(radius: 55)
                    .offset(x: 150, y: -310)

                ScrollView {
                    VStack(spacing: 28) {
                        VStack(spacing: 13) {
                            Image("WhatUpSplash")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 116, height: 116)
                                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                                .shadow(color: accent.opacity(0.20), radius: 18, y: 8)

                            Text("WhatUp!")
                                .font(.system(size: 35, weight: .bold, design: .rounded))
                                .foregroundStyle(.primary)

                            Text("Reste proche de ceux qui comptent.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 42)

                        VStack(alignment: .leading, spacing: 19) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(isSignup ? "Créer votre compte" : "Ravi de vous revoir")
                                    .font(.title2.weight(.bold))
                                Text(isSignup ? "Quelques détails et vous pourrez discuter." : "Connectez-vous pour retrouver vos conversations.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }

                            VStack(spacing: 12) {
                                if isSignup {
                                    HStack(spacing: 10) {
                                        Image(systemName: "person")
                                            .foregroundStyle(.secondary)
                                            .frame(width: 20)
                                        TextField("Nom affiché", text: $displayName)
                                            .textContentType(.name)
                                    }
                                    .padding(15)
                                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15))
                                }

                                HStack(spacing: 10) {
                                    Image(systemName: "envelope")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 20)
                                    TextField("Adresse e-mail", text: $email)
                                        .textContentType(.emailAddress)
                                        .keyboardType(.emailAddress)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                }
                                .padding(15)
                                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15))

                                HStack(spacing: 10) {
                                    Image(systemName: "lock")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 20)
                                    SecureField("Mot de passe", text: $password)
                                        .textContentType(isSignup ? .newPassword : .password)
                                }
                                .padding(15)
                                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15))
                            }

                            if !error.isEmpty {
                                Text(error)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .padding(.horizontal, 2)
                            }

                            Button {
                                Task { await submit() }
                            } label: {
                                HStack(spacing: 9) {
                                    if loading { ProgressView().tint(.white) }
                                    Text(isSignup ? "Créer mon compte" : "Se connecter")
                                        .font(.headline)
                                    Image(systemName: "arrow.right")
                                        .font(.subheadline.weight(.bold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(
                                    LinearGradient(colors: [accent, Color(red: 0.00, green: 0.57, blue: 0.76)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                )
                                .shadow(color: accent.opacity(0.23), radius: 12, y: 6)
                            }
                            .disabled(loading || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)

                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) { isSignup.toggle() }
                                error = ""
                            } label: {
                                HStack(spacing: 4) {
                                    Text(isSignup ? "Vous avez déjà un compte ?" : "Nouveau sur WhatUp ?")
                                        .foregroundStyle(.secondary)
                                    Text(isSignup ? "Se connecter" : "Créer un compte")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(accent)
                                }
                                .font(.subheadline)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 2)
                            }
                        }
                        .padding(22)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 27, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 27, style: .continuous)
                                .strokeBorder(.white.opacity(0.55), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.045), radius: 22, y: 10)
                        .padding(.horizontal, 22)

                        Text("Vos conversations, simplement.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.bottom, 24)
                    }
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func submit() async {
        loading = true
        defer { loading = false }
        error = ""
        do {
            if isSignup {
                try await api.signUp(email: email, password: password,
                                     displayName: displayName.isEmpty ? "WhatUp User" : displayName)
            } else {
                try await api.signIn(email: email, password: password)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct WhatUpHome: View {
    @ObservedObject private var api = SupabaseClient.shared
    @ObservedObject private var realtime = WhatUpRealtime.shared
    @State private var conversations:[ConversationDTO]=[]
    @AppStorage("whatup.pinned") private var pinned=""
    @State private var showNew=false
    @State private var showProfile=false
    @State private var loading=false
    @State private var error=""
    @State private var selectedID:String?
    @State private var toDelete:ConversationDTO?
    // Lu en dehors du split view : sur iPad, la colonne de gauche se déclare "compact".
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationSplitView {
            List(selection:$selectedID) {
                if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.red).listRowSeparator(.hidden) }
                if loading && conversations.isEmpty { ProgressView().frame(maxWidth:.infinity).listRowSeparator(.hidden) }
                if sorted.contains(where:{ $0.unread }) {
                    Section {
                        ForEach(sorted.filter { $0.unread }) { row($0) }
                    } header: {
                        HStack(spacing:6) {
                            Image("SuggestedIcon").resizable().scaledToFit()
                                .frame(width:18,height:18)
                                .accessibilityHidden(true)
                            Text("Suggérés")
                        }
                    }
                }
                if sorted.contains(where:{ !$0.unread }) {
                    Section("Messages") { ForEach(sorted.filter { !$0.unread }) { row($0) } }
                }
                if conversations.isEmpty && !loading {
                    ContentUnavailableView("Aucune conversation",systemImage:"bubble.left.and.bubble.right",
                                           description:Text("Commence une conversation avec un contact."))
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .refreshable { await load() }
            .scrollContentBackground(.hidden)
            .background(Color(uiColor:.systemGroupedBackground))
            .navigationTitle("WhatUp!")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .safeAreaInset(edge:.top, spacing:0) {
                Text("WhatUp!")
                    .font(.system(size:34,weight:.bold))
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal,20).padding(.bottom,8)
                    .background(Color(uiColor:.systemGroupedBackground))
                    .accessibilityAddTraits(.isHeader)
            }
            .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    Button { showProfile=true } label:{ Image(systemName:"person.fill") }
                        .accessibilityLabel("Mon profil")
                }
                ToolbarItem(placement:.topBarTrailing) {
                    Button { showNew=true } label:{ Image(systemName:"square.and.pencil") }.buttonStyle(.glassProminent).tint(.cyan)
                }
            }
            // Séparation entre la liste et la discussion (iPad uniquement).
            .overlay(alignment:.trailing) {
                if sizeClass == .regular {
                    Color(uiColor:.separator).frame(width:1).ignoresSafeArea()
                }
            }
        } detail: {
            if let c=conversations.first(where:{ $0.id==selectedID }) {
                ChatView(conversation:c, gone:{ selectedID=nil; Task{await load()} }).id(c.id)
            } else {
                ContentUnavailableView("WhatUp!",systemImage:"bubble.left.and.bubble.right.fill",
                                       description:Text("Sélectionne une conversation."))
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background(Color(uiColor:.systemBackground))
            }
        }
        .alert(deleteTitle, isPresented:Binding(get:{ toDelete != nil }, set:{ if !$0 { toDelete=nil } }), presenting:toDelete) { c in
            if c.isGroup {
                Button("Quitter le groupe",role:.destructive) { Task{await delete(c,forEveryone:false)} }
                if c.isAdmin == true {
                    Button("Supprimer pour tous",role:.destructive) { Task{await delete(c,forEveryone:true)} }
                }
            } else {
                Button("Supprimer",role:.destructive) { Task{await delete(c,forEveryone:false)} }
            }
            Button("Annuler",role:.cancel) {}
        } message: { c in
            Text(c.isGroup ? "« \(c.title) »" : "La discussion sera effacée pour toi seulement.")
        }
        .sheet(isPresented:$showNew) { NewConversationView { showNew=false; Task{await load()} }.presentationBackground(.regularMaterial) }
        .sheet(isPresented:$showProfile) { ProfileView().presentationBackground(.regularMaterial) }
        .task { await load() }
        .onChange(of: realtime.readRevision) { _,_ in Task{await load()} }
        .onChange(of: realtime.messageRevision) { _,_ in Task{await load()} }
    }

    private func row(_ c:ConversationDTO)->some View {
        NavigationLink(value:c.id) {
            HStack(spacing:6) {
                ConversationRowV2(conversation:c)
                if isPinned(c) { Image(systemName:"pin.fill").font(.caption).foregroundStyle(.orange) }
            }
        }
        // Chaque discussion dans sa propre carte, avec un petit espace entre elles.
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top:8,leading:22,bottom:8,trailing:22))
        .listRowBackground(
            RoundedRectangle(cornerRadius:16,style:.continuous)
                .fill(Color(uiColor:.secondarySystemGroupedBackground))
                .padding(.horizontal,10).padding(.vertical,4)
        )
        .swipeActions(edge:.leading) { pinButton(c).tint(.orange) }
        .swipeActions(edge:.trailing, allowsFullSwipe:false) { deleteButton(c).tint(.red) }
        .contextMenu { pinButton(c); deleteButton(c) }
    }

    private var deleteTitle:String {
        toDelete?.isGroup == true ? "Supprimer ce groupe ?" : "Supprimer cette discussion ?"
    }
    private func deleteButton(_ c:ConversationDTO)->some View {
        Button { toDelete=c } label:{ Label("Supprimer",systemImage:"trash") }
    }
    private func delete(_ c:ConversationDTO, forEveryone:Bool) async {
        do {
            if !c.isGroup { try await api.deleteConversation(conversationID:c.id) }
            else if forEveryone { try await api.deleteGroup(conversationID:c.id) }
            else if let uid=api.currentUser?.id { try await api.removeMember(conversationID:c.id,userID:uid) }
            if selectedID==c.id { selectedID=nil }
            await load()
        } catch { self.error=error.localizedDescription }
    }

    private func isPinned(_ c:ConversationDTO)->Bool { pinned.split(separator:",").contains(Substring(c.id)) }
    private var sorted:[ConversationDTO] {
        conversations.filter { isPinned($0) } + conversations.filter { !isPinned($0) }
    }
    private func pinButton(_ c:ConversationDTO)->some View {
        Button {
            var ids=pinned.split(separator:",").map(String.init)
            if isPinned(c) { ids.removeAll { $0==c.id } } else { ids.append(c.id) }
            withAnimation { pinned=ids.joined(separator:",") }
        } label:{
            Label(isPinned(c) ? "Désépingler" : "Épingler", systemImage:isPinned(c) ? "pin.slash" : "pin")
        }
    }

    private func load() async {
        loading=true
        do { conversations=try await api.conversations(); error="" } catch { self.error=error.localizedDescription }
        loading=false
    }
}

func parseDate(_ s:String)->Date? {
    ISO8601DateFormatter().date(from:s.replacingOccurrences(of:#"\.\d+"#,with:"",options:.regularExpression))
}

struct ConversationRowV2: View {
    let conversation:ConversationDTO
    var body:some View {
        HStack(spacing:12) {
            AvatarView(url:conversation.avatarURL, initials:conversation.avatar, size:54)
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    Text(conversation.title).font(.headline).lineLimit(1)
                    Spacer()
                    if let s=conversation.lastMessageAt { Text(Self.date(s)).font(.caption).foregroundStyle(.secondary) }
                }
                HStack {
                    Text(conversation.lastMessage ?? "Nouvelle conversation")
                        .font(.subheadline)
                        .foregroundStyle(conversation.unread ? .primary : .secondary)
                        .lineLimit(1)
                    Spacer()
                    if conversation.unread { Circle().fill(whatUpBlue).frame(width:10,height:10) }
                }
            }
        }
        .padding(.vertical,6)
    }
    static func date(_ s:String)->String {
        guard let d=parseDate(s) else{return""}
        return d.formatted(date:.omitted,time:.shortened)
    }
}

struct ChatView: View {
    @ObservedObject private var api=SupabaseClient.shared
    @ObservedObject private var realtime=WhatUpRealtime.shared
    let conversation:ConversationDTO
    let gone:()->Void
    @State private var showGroupInfo=false
    @AppStorage private var wallpaper:String
    @State private var showWallpaper=false
    init(conversation:ConversationDTO, gone:@escaping ()->Void) {
        self.conversation=conversation
        self.gone=gone
        _wallpaper=AppStorage(wrappedValue:"","whatup.wallpaper.\(conversation.id)")
    }
    @State private var messages:[MessageDTO]=[]
    @State private var text=""
    @State private var photoItem:PhotosPickerItem?
    @State private var showPhotos=false
    @State private var sending=false
    @State private var showLocation=false
    @State private var showCall=false
    @State private var error=""

    var body:some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing:10) {
                    ForEach(messages) { m in MessageBubbleV2(message:m).id(m.id) }
                }.padding(14)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .background { WallpaperView(value:wallpaper).ignoresSafeArea() }
            .onChange(of: messages.count) { _,_ in if let id=messages.last?.id { withAnimation{proxy.scrollTo(id,anchor:.bottom)} } }
            .safeAreaInset(edge:.bottom, spacing:0) { composer }
        }
        .navigationTitle(conversation.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if conversation.isGroup {
                ToolbarItem(placement:.topBarTrailing) {
                    Button { showGroupInfo=true } label:{ Image(systemName:"person.2.fill") }
                        .accessibilityLabel("Infos du groupe")
                }
            }
            ToolbarItem(placement:.topBarTrailing) {
                Button { showWallpaper=true } label:{ Image(systemName:"paintpalette") }
                    .accessibilityLabel("Fond d'écran")
            }
        }
        .sheet(isPresented:$showGroupInfo) { GroupInfoView(conversation:conversation, gone:gone) }
        .sheet(isPresented:$showWallpaper) { WallpaperPicker(value:$wallpaper).presentationDetents([.medium]) }
        .task { await load() }
        .photosPicker(isPresented:$showPhotos,selection:$photoItem,matching:.images)
        .onChange(of: realtime.messageRevision) { _,_ in Task{await load()} }
        .onChange(of: photoItem) { _,_ in Task{await sendPhoto()} }
        .sheet(isPresented:$showLocation) { LocationShareView { lat,lon in Task{await sendLocation(lat,lon)} }.presentationDetents([.medium]) }
        .alert("Appel",isPresented:$showCall) {
            Button("OK",role:.cancel){}
        } message:{ Text("La demande d'appel est prête. Un appel audio/vidéo réellement pair-à-pair nécessite ensuite un transport WebRTC et une signalisation dédiée.") }
        .overlay(alignment:.top) { if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red).padding(7).background(.thinMaterial).clipShape(Capsule()).padding(5) } }
    }

    private var composer: some View {
        HStack(alignment:.bottom,spacing:8) {
            Menu {
                Button { showPhotos=true } label:{ Label("Photo",systemImage:"photo") }
                Button { showLocation=true } label:{ Label("Localisation",systemImage:"location.fill") }
                Button { showCall=true } label:{ Label("Appel",systemImage:"phone.fill") }
            } label:{
                Image(systemName:"plus").font(.body.weight(.semibold))
                    .frame(width:40,height:40)
                    .glassEffect(.regular.interactive(),in:.circle)
            }
            TextField("Message…",text:$text,axis:.vertical)
                .lineLimit(1...5)
                .padding(.horizontal,14).padding(.vertical,9)
                .frame(minHeight:40)
                .glassEffect(.regular,in:.rect(cornerRadius:20))
            Button { Task{await sendText()} } label:{
                Image(systemName:"paperplane.fill").font(.subheadline)
                    .foregroundStyle(.white)
                    .frame(width:40,height:40)
                    .background(whatUpBlue,in:Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(sending || text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal,10).padding(.vertical,8)
    }

    private func load() async {
        do {
            messages=try await api.messages(conversationID:conversation.id); error=""
            if UIApplication.shared.applicationState == .active,
               (try? await api.markRead(conversationID:conversation.id)) != nil {
                realtime.didMarkRead()
            }
        } catch { self.error=error.localizedDescription }
    }
    private func sendText() async {
        let v=text.trimmingCharacters(in:.whitespacesAndNewlines); guard !v.isEmpty else{return}
        sending=true; defer{sending=false}
        text=""
        do { _=try await api.sendMessage(conversationID:conversation.id,body:v); await load() }
        catch { if text.isEmpty { text=v }; self.error=error.localizedDescription }
    }
    private func sendPhoto() async {
        guard let item=photoItem, let data=try? await item.loadTransferable(type:Data.self), let image=UIImage(data:data), let jpeg=image.jpegData(compressionQuality:0.82) else{return}
        sending=true; defer{sending=false}; photoItem=nil
        do { _=try await api.uploadMessagePhoto(data:jpeg,conversationID:conversation.id); await load() } catch{self.error=error.localizedDescription}
    }
    private func sendLocation(_ lat:Double,_ lon:Double) async {
        do { _=try await api.sendLocation(conversationID:conversation.id,latitude:lat,longitude:lon); await load() } catch{self.error=error.localizedDescription}
    }
}

let wallpaperPresets:[(id:String,name:String,colors:[Color])] = [
    ("", "Défaut", [Color(uiColor:.systemBackground), Color(uiColor:.systemBackground)]),
    ("blue", "Ciel", [.cyan.opacity(0.35), .blue.opacity(0.25)]),
    ("pink", "Aurore", [.pink.opacity(0.30), .orange.opacity(0.25)]),
    ("green", "Menthe", [.mint.opacity(0.35), .green.opacity(0.20)]),
    ("purple", "Lavande", [.purple.opacity(0.30), .indigo.opacity(0.25)])
]

func wallpaperFile(_ name:String)->URL {
    URL.documentsDirectory.appending(path:"wallpaper-\(name).jpg")
}

struct WallpaperView: View {
    let value:String
    var body:some View {
        ZStack {
            Color(uiColor:.systemBackground)
            if value.hasPrefix("photo:"),
               let image=UIImage(contentsOfFile:wallpaperFile(String(value.dropFirst(6))).path) {
                Color.clear
                    .overlay { Image(uiImage:image).resizable().scaledToFill() }
                    .overlay { Color(uiColor:.systemBackground).opacity(0.2) }
                    .clipped()
            } else if let preset=wallpaperPresets.first(where:{ $0.id==value }) {
                LinearGradient(colors:preset.colors,startPoint:.top,endPoint:.bottom)
            }
        }
    }
}

struct WallpaperPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var value:String
    @State private var item:PhotosPickerItem?
    var body:some View {
        NavigationStack {
            List {
                ForEach(wallpaperPresets,id:\.id) { preset in
                    Button { choose(preset.id) } label:{
                        HStack(spacing:14) {
                            RoundedRectangle(cornerRadius:8)
                                .fill(LinearGradient(colors:preset.colors,startPoint:.top,endPoint:.bottom))
                                .frame(width:36,height:48)
                                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(.secondary.opacity(0.4)))
                            Text(preset.name).foregroundStyle(.primary)
                            Spacer()
                            if value==preset.id { Image(systemName:"checkmark") }
                        }
                    }
                }
                PhotosPicker(selection:$item,matching:.images) {
                    Label("Choisir une photo",systemImage:"photo")
                }
            }
            .navigationTitle("Fond d'écran")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("OK") { dismiss() } } }
            .onChange(of:item) { _,_ in Task { await usePhoto() } }
        }
    }
    private func choose(_ new:String) {
        if value.hasPrefix("photo:") { try? FileManager.default.removeItem(at:wallpaperFile(String(value.dropFirst(6)))) }
        value=new
    }
    private func usePhoto() async {
        guard let data=try? await item?.loadTransferable(type:Data.self), let image=UIImage(data:data) else { return }
        let scale=min(1, 2000/max(image.size.width,image.size.height))
        let size=CGSize(width:image.size.width*scale,height:image.size.height*scale)
        let small=image.preparingThumbnail(of:size) ?? image
        let name=UUID().uuidString
        guard let jpeg=small.jpegData(compressionQuality:0.85), (try? jpeg.write(to:wallpaperFile(name))) != nil else { return }
        choose("photo:"+name)
        dismiss()
    }
}

struct MessageBubbleV2: View {
    let message:MessageDTO
    var body:some View {
        HStack {
            if message.isMine { Spacer(minLength:40) }
            VStack(alignment:message.isMine ? .trailing:.leading,spacing:5) {
                if !message.isMine { Text(message.senderName).font(.caption.bold()).foregroundStyle(.secondary) }
                if message.kind=="image", let s=message.attachmentURL, let url=URL(string:s) {
                    AsyncImage(url:url) { phase in
                        if let img=phase.image { img.resizable().scaledToFit().frame(maxWidth:280).clipShape(RoundedRectangle(cornerRadius:18)) }
                        else { ProgressView().frame(width:180,height:150) }
                    }
                } else if message.kind=="location", let lat=message.latitude, let lon=message.longitude {
                    VStack(alignment:.leading,spacing:5) {
                        Image(systemName:"location.fill").font(.title2)
                        Text("Position partagée").font(.headline)
                        Text(String(format:"%.5f, %.5f",lat,lon)).font(.caption).foregroundStyle(.secondary)
                    }.padding(12).background(.thinMaterial).clipShape(RoundedRectangle(cornerRadius:18))
                } else {
                    Text(message.body).padding(.horizontal,13).padding(.vertical,10)
                        .foregroundStyle(message.isMine ? .white:.primary)
                        .background(message.isMine ? whatUpBlue : Color(uiColor:.systemGray5))
                        .clipShape(RoundedRectangle(cornerRadius:18))
                }
                if let d=parseDate(message.createdAt) {
                    Text(d.formatted(date:.omitted,time:.shortened)).font(.caption2).foregroundStyle(.secondary)
                }
            }
            if !message.isMine { Spacer(minLength:40) }
        }
    }
}

struct NewConversationView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var api=SupabaseClient.shared
    let done:()->Void
    @State private var query=""
    @State private var contacts:[ContactDTO]=[]
    @State private var selected:Set<String>=[]
    @State private var groupName=""
    @State private var groupMode=false
    @State private var error=""

    var body:some View {
        NavigationStack {
            List {
                Section {
                    Picker("Type",selection:$groupMode) { Text("Privé").tag(false); Text("Groupe").tag(true) }.pickerStyle(.segmented)
                    TextField("Rechercher un nom ou @pseudo",text:$query)
                    Button("Rechercher"){Task{await search()}}.buttonStyle(.glassProminent).tint(.cyan)
                    if groupMode { TextField("Nom du groupe",text:$groupName) }
                }
                Section("Contacts") {
                    ForEach(contacts) { c in
                        Button {
                            if groupMode { if selected.contains(c.id){selected.remove(c.id)}else{selected.insert(c.id)} }
                            else { Task{await start(c)} }
                        } label:{
                            HStack {
                                AvatarView(url:c.avatarURL,initials:String(c.displayName.prefix(1)),size:42)
                                VStack(alignment:.leading){Text(c.displayName).foregroundStyle(.primary);Text("@\(c.username)").font(.caption).foregroundStyle(.secondary)}
                                Spacer()
                                if groupMode { Image(systemName:selected.contains(c.id) ? "checkmark.circle.fill":"circle").foregroundStyle(.cyan) }
                                else { Image(systemName:"message.fill").foregroundStyle(.cyan) }
                            }.padding(8).glassEffect(.regular,in:.rect(cornerRadius:18))
                        }.buttonStyle(.plain).listRowBackground(Color.clear)
                    }
                }
                if groupMode {
                    Section {
                        Button("Créer le groupe") { Task{await createGroup()} }.buttonStyle(.glassProminent).tint(.cyan)
                            .disabled(groupName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || selected.isEmpty)
                    }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red).font(.footnote) }
            }.scrollContentBackground(.hidden).background(Color(uiColor:.systemGroupedBackground))
                .navigationTitle("Nouveau message")
                .toolbar { ToolbarItem(placement:.cancellationAction){
                    Button { dismiss() } label: { Image(systemName:"xmark") }.accessibilityLabel("Fermer")
                } }
        }
    }
    private func search()async{do{contacts=try await api.searchContacts(query:query)}catch{self.error=error.localizedDescription}}
    private func start(_ c:ContactDTO)async{do{_=try await api.startConversation(with:c.id);done()}catch{self.error=error.localizedDescription}}
    private func createGroup()async{do{_=try await api.createGroup(name:groupName,memberIDs:Array(selected));done()}catch{self.error=error.localizedDescription}}
}

struct ProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var api=SupabaseClient.shared
    @State private var name=""
    @State private var username=""
    @State private var photoItem:PhotosPickerItem?
    @State private var showPicker=false
    @State private var error=""
    @State private var saving=false
    @State private var uploading=false

    private var changed:Bool {
        name != (api.profile?.displayName ?? "") || username != (api.profile?.username ?? "")
    }

    var body:some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing:12) {
                        Button { showPicker=true } label: {
                            AvatarView(url:api.profile?.avatarURL,initials:String((api.profile?.displayName ?? "W").prefix(1)),size:108)
                                .overlay { if uploading { ProgressView() } }
                                .overlay(alignment:.bottomTrailing) {
                                    Image(systemName:"camera.fill")
                                        .font(.footnote)
                                        .foregroundStyle(.white)
                                        .frame(width:32,height:32)
                                        .background(.cyan,in:Circle())
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Changer la photo")
                        VStack(spacing:2) {
                            Text(api.profile?.displayName ?? "").font(.title2.bold())
                            Text("@\(api.profile?.username ?? "")").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth:.infinity)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                Section {
                    LabeledContent("Nom") {
                        TextField("Ton nom",text:$name).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Pseudo") {
                        TextField("pseudo",text:$username)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of:username) { _,v in if v != v.lowercased() { username=v.lowercased() } }
                    }
                } footer: {
                    if !error.isEmpty { Text(error).foregroundStyle(.red) }
                }
                Section {
                    Button(role:.destructive) { api.signOut(); dismiss() } label: {
                        Text("Se déconnecter").frame(maxWidth:.infinity)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Profil")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button { dismiss() } label: { Image(systemName:"xmark") }
                        .accessibilityLabel("Fermer")
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button { Task{await save()} } label: { Image(systemName:"checkmark") }
                        .tint(.cyan)
                        .disabled(saving || !changed)
                        .accessibilityLabel("Enregistrer")
                }
            }
            .photosPicker(isPresented:$showPicker,selection:$photoItem,matching:.images)
            .onAppear { name=api.profile?.displayName ?? ""; username=api.profile?.username ?? "" }
            .onChange(of:photoItem) { _,_ in Task{await uploadPhoto()} }
        }
    }
    private func save() async {
        saving=true; defer{saving=false}
        do { try await api.updateProfile(displayName:name,username:username); error=""; dismiss() }
        catch { self.error=error.localizedDescription }
    }
    private func uploadPhoto() async {
        guard let item=photoItem else { return }
        uploading=true; defer{uploading=false}
        guard let d=try? await item.loadTransferable(type:Data.self), let i=UIImage(data:d), let j=i.jpegData(compressionQuality:0.84) else { return }
        do { _=try await api.updateAvatar(data:j); error="" }
        catch { self.error=error.localizedDescription }
    }
}

struct AvatarView: View {
    let url:String?
    let initials:String
    let size:CGFloat
    var body:some View {
        Group {
            if let s=url,let u=URL(string:s) {
                AsyncImage(url:u){phase in
                    if let image=phase.image {image.resizable().scaledToFill()}
                    else{placeholder}
                }
            } else { placeholder }
        }.frame(width:size,height:size).clipShape(Circle())
    }
    private var placeholder:some View {
        Circle().fill(LinearGradient(colors:[.cyan,.blue],startPoint:.topLeading,endPoint:.bottomTrailing))
            .overlay(Text(initials.uppercased()).font(.title2.bold()).foregroundStyle(.white))
    }
}

@MainActor
final class LocationProvider: NSObject, ObservableObject, CLLocationManagerDelegate {
    let manager=CLLocationManager()
    @Published var location:CLLocation?
    override init(){super.init();manager.delegate=self;manager.desiredAccuracy=kCLLocationAccuracyBest}
    func request(){manager.requestWhenInUseAuthorization();manager.requestLocation()}
    nonisolated func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]){let last=locations.last;Task{@MainActor in self.location=last}}
    nonisolated func locationManager(_ manager:CLLocationManager,didFailWithError error:Error){}
}

struct LocationShareView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var loc=LocationProvider()
    let share:(Double,Double)->Void
    var body:some View {
        VStack(spacing:18) {
            Image(systemName:"location.circle.fill").font(.system(size:54)).foregroundStyle(.cyan)
            Text("Partager ma position").font(.title2.bold())
            if let l=loc.location {
                Text(String(format:"%.5f, %.5f",l.coordinate.latitude,l.coordinate.longitude)).foregroundStyle(.secondary)
                Button("Partager"){share(l.coordinate.latitude,l.coordinate.longitude);dismiss()}.buttonStyle(.glassProminent).tint(.cyan)
            } else {
                ProgressView("Localisation…")
                Button("Autoriser / réessayer"){loc.request()}.buttonStyle(.glass)
            }
        }.padding(30).task{loc.request()}
    }
}
