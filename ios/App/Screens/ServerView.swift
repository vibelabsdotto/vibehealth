import AuthenticationServices
import SwiftUI

struct ServerView: View {
    let model: AppModel
    @State private var address = ""
    @State private var code = ""
    @State private var problem: String?
    @State private var isWorking = false
    @State private var isDeleting = false

    private var server: ServerSync { model.server }

    var body: some View {
        Form {
            if server.isSignedIn { account } else { signIn }
        }
        .scrollContentBackground(.hidden)
        .background(Color.paper)
        .navigationTitle("Datensicherung")
        .toolbarTitleDisplayMode(.inline)
        .onAppear { address = server.address.absoluteString }
        .confirmationDialog("Kopie auf dem Server löschen?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Server-Daten löschen", role: .destructive) { run { try await server.deleteServerData() } }
        } message: {
            Text("Alle Tage und dein Journal auf dem Server verschwinden, verbundene KIs verlieren den Zugriff. Auf diesem iPhone bleibt alles.")
        }
    }

    static func summary(_ server: ServerSync) -> String {
        switch server.state {
        case .signedOut: String(localized: "Nicht angemeldet")
        case .upToDate: String(localized: "Aktuell")
        case .syncing: String(localized: "Überträgt …")
        case .offline: String(localized: "Offline")
        case .unreachable: String(localized: "Nicht erreichbar")
        case .expired: String(localized: "Neu anmelden")
        }
    }

    // MARK: Signed in

    @ViewBuilder private var account: some View {
        Section {
            LabeledContent("Status", value: Self.summary(server))
            LabeledContent("Letzter Abgleich", value: server.lastSuccess.map(StatusLine.moment) ?? String(localized: "noch keiner"))
            LabeledContent("Adresse", value: server.address.host() ?? "")
            Button("Jetzt abgleichen", action: server.push).disabled(server.state == .syncing)
        } footer: { Group {
            switch server.state {
            case .offline: Text("Deine Daten sind auf diesem iPhone gespeichert. Der Abgleich folgt, sobald du online bist.")
            case .unreachable: Text("Server gerade nicht erreichbar. Deine Daten bleiben auf diesem iPhone.")
            default: Text("Dein iPhone schickt Tageswerte, Puls pro Minute\(model.isMoodEnabled ? String(localized: " und dein Journal") : ""). Lesen kannst nur du und jede KI, die du selbst verbindest.")
            }
        }.foregroundStyle(Color.muted) }
        if let problem { Section { Text(problem).foregroundStyle(Level.recharge.tint) } }
        Section {
            Button("Abmelden") { run { await server.signOut() } }
            Button("Server-Daten löschen", role: .destructive) { isDeleting = true }
        }
        .disabled(isWorking)
    }

    // MARK: Signed out

    @ViewBuilder private var signIn: some View {
        Section {
            AppleSignIn(server: server, problem: $problem)
            .frame(height: 50)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .disabled(isWorking)
        } header: {
            Text(server.state == .expired ? "Deine Anmeldung ist abgelaufen." : "Deine Daten sichern")
                .font(.title3.weight(.semibold)).textCase(nil).foregroundStyle(Color.ink)
        } footer: { Group {
            Text("Eine Kopie liegt dann auf deinem Server. Ein neues iPhone hat alles wieder, und deine KI kann sie lesen, wenn du sie verbindest. Ohne Anmeldung bleibt alles auf diesem iPhone.")
        }.foregroundStyle(Color.muted) }
        if let problem { Section { Text(problem).foregroundStyle(Level.recharge.tint) } }
        Section {
            TextField("Code vom Server", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Mit Code anmelden") { run { try await server.signIn(code: code.trimmingCharacters(in: .whitespaces)); code = "" } }
                .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || isWorking)
        } header: { Text("Eigener Server") } footer: { Text("Der Einrichtungscode steht in den Einstellungen deines Servers.").foregroundStyle(Color.muted) }
        Section {
            TextField("Adresse", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit(saveAddress)
            if address != server.address.absoluteString { Button("Adresse übernehmen", action: saveAddress) }
            if server.address != ServerSync.standard {
                Button("Zurück zur Standardadresse") { server.address = ServerSync.standard; address = server.address.absoluteString }
            }
        }
    }

    private func saveAddress() {
        guard let url = URL(string: address.trimmingCharacters(in: CharacterSet(charactersIn: " /"))), url.scheme == "https" || url.host() == "localhost",
              url.host() != nil else {
            problem = String(localized: "Die Adresse muss mit https:// beginnen.")
            return
        }
        problem = nil
        server.address = url
        address = url.absoluteString
    }

    private func run(_ action: @escaping () async throws -> Void) {
        problem = nil
        isWorking = true
        Task {
            do { try await action() } catch let failure as ServerSync.Failure { problem = failure.message } catch {
                problem = String(localized: "Server gerade nicht erreichbar. Deine Daten bleiben auf diesem iPhone.")
            }
            isWorking = false
        }
    }
}

struct AppleSignIn: View {
    let server: ServerSync
    @Binding var problem: String?
    var done: () -> Void = {}
    @State private var isWorking = false

    var body: some View {
        SignInWithAppleButton(.signIn) { $0.requestedScopes = [] } onCompletion: { result in
            problem = nil
            switch result {
            case let .success(authorization):
                guard let token = (authorization.credential as? ASAuthorizationAppleIDCredential)?.identityToken,
                      let text = String(data: token, encoding: .utf8) else { return }
                isWorking = true
                Task {
                    do {
                        try await server.signIn(appleToken: text)
                        done()
                    } catch let failure as ServerSync.Failure { problem = failure.message } catch {
                        problem = String(localized: "Server gerade nicht erreichbar. Deine Daten bleiben auf diesem iPhone.")
                    }
                    isWorking = false
                }
            case let .failure(error):
                if (error as? ASAuthorizationError)?.code != .canceled {
                    problem = String(localized: "Die Anmeldung mit Apple hat nicht geklappt. Versuch es gleich noch einmal.")
                }
            }
        }
        .signInWithAppleButtonStyle(.white)
        .clipShape(.capsule)
        .opacity(isWorking ? 0.5 : 1)
        .disabled(isWorking)
    }
}

/// Lets an AI read your data through MCP.
struct ConnectView: View {
    let server: ServerSync
    @State private var code: ServerSync.ConnectCode?
    @State private var token: String?
    @State private var clients: [ServerSync.Client]?
    @State private var problem: String?
    @State private var copied: String?

    private var endpoint: String { server.address.appending(path: "mcp").absoluteString }

    var body: some View {
        Form {
            Section {
                copyRow(endpoint, label: "Adresse kopieren")
            } header: { Text("1. Adresse eintragen") } footer: { Group {
                Text("In Claude: Einstellungen, Connectors, eigenen Connector hinzufügen. In ChatGPT und anderen heißt es ähnlich.")
            }.foregroundStyle(Color.muted) }
            Section {
                if let code, Date(timeIntervalSince1970: code.expires) > .now {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let left = max(Int(code.expires - context.date.timeIntervalSince1970), 0)
                        VStack(alignment: .leading, spacing: 4) {
                            Button { copy(code.code) } label: {
                                HStack {
                                    Text(code.code).font(.system(.largeTitle, weight: .heavy)).monospacedDigit().tracking(3).foregroundStyle(left > 0 ? Color.ink : Color.muted)
                                    Spacer()
                                    Image(systemName: copied == code.code ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace))
                                }
                            }
                            .disabled(left == 0).accessibilityHint("Code kopieren")
                            Text(left > 0 ? "Gilt noch \(left / 60):\(String(format: "%02d", left % 60)) Minuten" : "Abgelaufen")
                                .font(.subheadline).monospacedDigit().foregroundStyle(Color.muted)
                        }
                    }
                }
                Button(code == nil ? "Code anzeigen" : "Neuer Code") { run { code = try await server.connectCode() } }
            } header: { Text("2. Mit Code bestätigen") } footer: { Group {
                Text("Deine KI öffnet eine Seite, die nach diesem Code fragt. So kommt niemand ohne dein iPhone an deine Daten.")
            }.foregroundStyle(Color.muted) }
            Section("Verbunden") {
                if let clients {
                    if clients.isEmpty { Text("Noch keine KI verbunden.").foregroundStyle(Color.muted) }
                    ForEach(clients) { client in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(client.name)
                            Text(client.used.map { String(localized: "Zuletzt \(StatusLine.moment(Date(timeIntervalSince1970: $0)))") } ?? String(localized: "Noch nicht benutzt"))
                                .font(.subheadline).foregroundStyle(Color.muted)
                        }
                        .swipeActions { Button("Trennen", role: .destructive) { remove(client) } }
                        .contextMenu { Button("Trennen", systemImage: "xmark", role: .destructive) { remove(client) } }
                    }
                } else if problem == nil {
                    ProgressView()
                }
            }
            Section {
                if let token {
                    copyRow(token, label: "Schlüssel kopieren")
                } else {
                    Button("Schlüssel erstellen") { run { token = try await server.accessToken(name: String(localized: "Schlüssel")); await load() } }
                }
            } header: { Text("Für Programme ohne Anmeldeseite") } footer: { Group {
                Text(token == nil ? "Ein fester Schlüssel für Clients, die nur einen Bearer-Token kennen." : "Du siehst den Schlüssel nur jetzt. Wer ihn hat, kann deine Daten lesen.")
            }.foregroundStyle(Color.muted) }
            if let problem { Section { Text(problem).foregroundStyle(Level.recharge.tint) } }
        }
        .scrollContentBackground(.hidden)
        .background(Color.paper)
        .navigationTitle("Mit deiner KI verbinden")
        .toolbarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sensoryFeedback(.success, trigger: copied) { $1 != nil }
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        copied = text
        Task { try? await Task.sleep(for: .seconds(2)); copied = nil }
    }

    private func copyRow(_ text: String, label: LocalizedStringKey) -> some View {
        Button { copy(text) } label: {
            HStack {
                Text(text).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.ink)
                Spacer()
                Image(systemName: copied == text ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace))
            }
        }
        .accessibilityLabel(label)
    }

    private func load() async {
        do { clients = try await server.clients(); problem = nil } catch let failure as ServerSync.Failure { problem = failure.message } catch {
            problem = String(localized: "Server gerade nicht erreichbar.")
        }
    }

    private func remove(_ client: ServerSync.Client) { run { try await server.remove(client); await load() } }

    private func run(_ action: @escaping () async throws -> Void) {
        problem = nil
        Task {
            do { try await action() } catch let failure as ServerSync.Failure { problem = failure.message } catch {
                problem = String(localized: "Server gerade nicht erreichbar.")
            }
        }
    }
}
