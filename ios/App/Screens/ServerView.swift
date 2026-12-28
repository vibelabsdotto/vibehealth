import AuthenticationServices
import SwiftUI

struct ServerView: View {
    let model: AppModel
    @State private var address = ""
    @State private var code = ""
    @State private var problem: String?
    @State private var isWorking = false
    @State private var isDeleting = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.palette) private var palette

    private var server: ServerSync { model.server }

    var body: some View {
        Form {
            if server.isSignedIn { account } else { signIn }
        }
        .scrollContentBackground(.hidden)
        .background(palette.ground)
        .navigationTitle("Dein Server")
        .toolbarTitleDisplayMode(.inline)
        .onAppear { address = server.address.absoluteString }
        .confirmationDialog("Kopie auf dem Server löschen?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Server-Daten löschen", role: .destructive) { run { try await server.deleteServerData() } }
        } message: {
            Text("Alle Tage, Stimmungen und Notizen auf dem Server verschwinden, verbundene KIs verlieren den Zugriff. Auf diesem iPhone bleibt alles.")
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
        } footer: {
            switch server.state {
            case .offline: Text("Deine Daten sind auf diesem iPhone gespeichert. Der Abgleich folgt, sobald du online bist.")
            case .unreachable: Text("Server gerade nicht erreichbar. Deine Daten bleiben auf diesem iPhone.")
            default: Text("Dein iPhone schickt Tageswerte, Puls pro Minute\(model.isMoodEnabled ? String(localized: ", Stimmung und Notizen") : ""). Lesen kannst nur du und jede KI, die du selbst verbindest.")
            }
        }
        if let problem { Section { Text(problem).foregroundStyle(.red) } }
        Section {
            Button("Abmelden") { run { await server.signOut() } }
            Button("Server-Daten löschen", role: .destructive) { isDeleting = true }
        }
        .disabled(isWorking)
    }

    // MARK: Signed out

    @ViewBuilder private var signIn: some View {
        Section {
            SignInWithAppleButton(.signIn) { $0.requestedScopes = [] } onCompletion: { result in
                switch result {
                case let .success(authorization):
                    guard let token = (authorization.credential as? ASAuthorizationAppleIDCredential)?.identityToken,
                          let text = String(data: token, encoding: .utf8) else { return }
                    run { try await server.signIn(appleToken: text) }
                case let .failure(error):
                    if (error as? ASAuthorizationError)?.code != .canceled {
                        problem = String(localized: "Die Anmeldung mit Apple hat nicht geklappt. Versuch es gleich noch einmal.")
                    }
                }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 50)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .disabled(isWorking)
        } header: {
            Text(server.state == .expired ? "Deine Anmeldung ist abgelaufen." : "Eine Kopie auf deinem Server")
                .font(.title3.weight(.semibold)).textCase(nil).foregroundStyle(palette.text)
        } footer: {
            Text("Damit fragst du deine KI nach deinem Schlaf, und ein neues iPhone hat alles wieder. Ohne Anmeldung bleibt alles auf diesem iPhone.")
        }
        if let problem { Section { Text(problem).foregroundStyle(.red) } }
        Section {
            TextField("Code vom Server", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled().monospaced()
            Button("Mit Code anmelden") { run { try await server.signIn(code: code.trimmingCharacters(in: .whitespaces)); code = "" } }
                .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || isWorking)
        } header: { Text("Eigener Server") } footer: { Text("Der Einrichtungscode steht in den Einstellungen deines Servers.") }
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

/// Lets an AI read your data through MCP.
struct ConnectView: View {
    let server: ServerSync
    @State private var code: ServerSync.ConnectCode?
    @State private var token: String?
    @State private var clients: [ServerSync.Client]?
    @State private var problem: String?
    @State private var copied: String?
    @Environment(\.palette) private var palette

    private var endpoint: String { server.address.appending(path: "mcp").absoluteString }

    var body: some View {
        Form {
            Section {
                copyRow(endpoint, label: "Adresse kopieren")
            } header: { Text("1. Adresse eintragen") } footer: {
                Text("In Claude: Einstellungen, Connectors, eigenen Connector hinzufügen. In ChatGPT und anderen heißt es ähnlich.")
            }
            Section {
                if let code, Date(timeIntervalSince1970: code.expires) > .now {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let left = max(Int(code.expires - context.date.timeIntervalSince1970), 0)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(code.code).font(.system(.largeTitle, weight: .heavy).width(.condensed)).monospacedDigit().tracking(3)
                                .foregroundStyle(left > 0 ? palette.text : palette.secondary)
                                .textSelection(.enabled)
                            Text(left > 0 ? "Gilt noch \(left / 60):\(String(format: "%02d", left % 60)) Minuten" : "Abgelaufen")
                                .font(.subheadline).monospacedDigit().foregroundStyle(palette.secondary)
                        }
                    }
                }
                Button(code == nil ? "Code anzeigen" : "Neuer Code") { run { code = try await server.connectCode() } }
            } header: { Text("2. Mit Code bestätigen") } footer: {
                Text("Deine KI öffnet eine Seite, die nach diesem Code fragt. So kommt niemand ohne dein iPhone an deine Daten.")
            }
            Section("Verbunden") {
                if let clients {
                    if clients.isEmpty { Text("Noch keine KI verbunden.").foregroundStyle(palette.secondary) }
                    ForEach(clients) { client in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(client.name)
                            Text(client.used.map { String(localized: "Zuletzt \(StatusLine.moment(Date(timeIntervalSince1970: $0)))") } ?? String(localized: "Noch nicht benutzt"))
                                .font(.subheadline).foregroundStyle(palette.secondary)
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
            } header: { Text("Für Programme ohne Anmeldeseite") } footer: {
                Text(token == nil ? "Ein fester Schlüssel für Clients, die nur einen Bearer-Token kennen." : "Du siehst den Schlüssel nur jetzt. Wer ihn hat, kann deine Daten lesen.")
            }
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
        }
        .scrollContentBackground(.hidden)
        .background(palette.ground)
        .navigationTitle("Mit deiner KI verbinden")
        .toolbarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sensoryFeedback(.success, trigger: copied) { $1 != nil }
    }

    private func copyRow(_ text: String, label: LocalizedStringKey) -> some View {
        Button {
            UIPasteboard.general.string = text
            copied = text
            Task { try? await Task.sleep(for: .seconds(2)); copied = nil }
        } label: {
            HStack {
                Text(text).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle).foregroundStyle(palette.text)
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
