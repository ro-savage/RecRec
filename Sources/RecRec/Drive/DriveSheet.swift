import SwiftUI
import UniformTypeIdentifiers

struct DriveSheet: View {
    @ObservedObject var studio: Studio
    let action: DriveAction
    @StateObject private var model = DriveModel()
    @State private var copied = false
    @State private var confirmDisconnect = false

    private var destination: DriveConnection? { model.candidate ?? model.connection }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: model.link == nil ? "icloud.and.arrow.up" : "checkmark.circle.fill")
                    .font(.title).foregroundStyle(model.link == nil ? Color.periwinkle : Color.minty)
                VStack(alignment: .leading, spacing: 3) {
                    Text(heading).font(.title2.bold())
                    if let movie = model.movie {
                        Text(movie.name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            if let destination {
                folder(destination)
            } else if model.stage == nil {
                setup
            }
            if let stage = model.stage {
                progress(stage)
            } else if let link = model.link {
                result(link)
            }
            if let problem = model.problem {
                Text(problem).font(.callout).foregroundStyle(Color.coral)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if model.stage == nil && model.link == nil {
                if model.uploadedID == nil {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "link").foregroundStyle(Color.periwinkle)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Anyone with the link can view").fontWeight(.semibold)
                            Text("Upload shares a new 1080p MP4 of the full edit. Visible captions are included. The folder’s sharing settings stay unchanged.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                controls
            }
        }
        .padding(24).frame(width: 520).background(Color.panel)
        .interactiveDismissDisabled(model.stage != nil)
        .onAppear {
            if action == .upload, let directory = studio.directory {
                model.open(DriveMovie(project: studio.project, directory: directory,
                                      captions: studio.showCaptions && !studio.project.timelineCaptions.isEmpty))
            } else { model.open(nil) }
        }
        .alert("Disconnect Google Drive?", isPresented: $confirmDisconnect) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) { model.disconnect() }
        } message: {
            Text("This removes the saved account and folder from this Mac’s Keychain. Uploaded videos and sharing links stay on Drive.")
        }
    }

    private var heading: String {
        if model.link != nil { return "Your video is ready to share" }
        if model.stage == nil && model.uploadedID != nil { return "Uploaded · Link not verified" }
        if model.candidate != nil { return "Use this Drive folder?" }
        if action == .settings { return "Google Drive" }
        return destination == nil && model.stage == nil ? "Connect Google Drive" : "Upload to Google Drive"
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.bundled != nil || model.client != nil {
                Text("Sign in with your Google account and choose a folder in your browser.").font(.headline)
                Text("RecRec asks for access to items you choose and videos it creates. Confirm the account and folder to save this connection in Keychain.").foregroundStyle(.secondary)
                if model.client != nil {
                    Button("Choose another JSON file…") { chooseClient() }.buttonStyle(.link)
                }
            } else {
                Text("This local build needs a Google Desktop client once. If you have the JSON file, import it below.").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 10) {
                    Text("1. In one [Google Cloud project](https://console.cloud.google.com/projectcreate), enable the [Drive API](https://console.cloud.google.com/apis/library/drive.googleapis.com) and [Picker API](https://console.cloud.google.com/apis/library/picker.googleapis.com).")
                    Text("2. Set up [Google Auth](https://console.cloud.google.com/auth/branding). Add your account under [Test users](https://console.cloud.google.com/auth/audience) if testing, and add drive.file under [Data Access](https://console.cloud.google.com/auth/scopes).")
                    Text("3. [Create an OAuth client](https://console.cloud.google.com/auth/clients/create) for a **Desktop app**. Download its JSON file and keep it private.")
                }.tint(Color.periwinkle).lineSpacing(2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tile, in: RoundedRectangle(cornerRadius: 13))
    }

    private func folder(_ account: DriveConnection) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill").font(.title2).foregroundStyle(Color.periwinkle)
            VStack(alignment: .leading, spacing: 4) {
                Text(account.folderName).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(account.account).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Link("Open folder", destination: account.folderURL).foregroundStyle(Color.periwinkle)
        }
        .padding(16).background(Color.tile, in: RoundedRectangle(cornerRadius: 13))
    }

    private func progress(_ stage: DriveModel.Stage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            let measured = stage == .rendering || stage == .uploading
            if measured { ProgressView(value: model.fraction) }
            HStack {
                if !measured { ProgressView().controlSize(.small) }
                Text(model.cancelling ? "Cancelling…" : stage.rawValue)
                if measured { Text(model.fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
                Spacer()
                if stage.canCancel {
                    Button("Cancel") { model.cancel() }.keyboardShortcut(.cancelAction).disabled(model.cancelling)
                }
            }
        }
    }

    private func result(_ link: URL) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Anyone with the link can view", systemImage: "link").font(.headline)
            Text(link.absoluteString).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(copied ? "Copied" : "Copy link") {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(link.absoluteString, forType: .string)
                }.keyboardShortcut(.defaultAction)
                Link("Open in Drive", destination: link).foregroundStyle(Color.periwinkle)
                Spacer()
                Button("Done") { studio.driveSheet = nil }.keyboardShortcut(.cancelAction)
            }
        }
    }

    private var controls: some View {
        HStack {
            Button(model.candidate == nil ? "Done" : "Cancel") { studio.driveSheet = nil }.keyboardShortcut(.cancelAction)
            Spacer()
            if model.uploadedID != nil {
                Button("Retry sharing") { model.retrySharing() }
            } else if model.candidate != nil {
                Button(action == .upload ? "Save and upload" : "Use this folder") { model.accept() }
                    .buttonStyle(.borderedProminent)
            } else if model.connection != nil {
                if action == .settings {
                    Button("Disconnect…") { confirmDisconnect = true }
                }
                Button("Change account or folder…") { model.connect() }
                if action == .upload {
                    Button("Upload") { model.retryUpload() }.buttonStyle(.borderedProminent)
                }
            } else if model.bundled != nil || model.client != nil {
                Button("Connect Google Drive…") { model.connect() }.keyboardShortcut(.defaultAction)
            } else {
                Button("Import client JSON…") { chooseClient() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func chooseClient() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.prompt = "Import"
        picker.message = "Choose your Google OAuth Desktop client JSON file."
        guard picker.runModal() == .OK, let url = picker.url else { return }
        model.importClient(url)
    }
}
