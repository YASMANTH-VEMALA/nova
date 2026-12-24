import AppIntents
import UIKit
import UniformTypeIdentifiers

/// Nova's actions inside the Shortcuts app. They use the unlocked session from the app, so no Shortcut key is needed.
struct NovaIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

@MainActor
private func callAssist(_ body: [String: Any]) async throws -> J {
    let store = Store()
    guard !store.server.isEmpty else { throw NovaIntentError(message: "Open Nova and add your server address first.") }
    do {
        return try await store.api("/api/assist", "POST", body, signal: false)
    } catch let error as APIError where error.status == 401 {
        throw NovaIntentError(message: "Nova is locked. Open Nova and enter your PIN.")
    } catch {
        throw NovaIntentError(message: error.localizedDescription)
    }
}

private func assistBody(screenshot: IntentFile?, message: String?, person: String?) throws -> [String: Any] {
    var body: [String: Any] = ["message": message ?? "", "person": person ?? ""]
    if let screenshot {
        guard let image = UIImage(data: screenshot.data), let url = jpegDataURL(image) else {
            throw NovaIntentError(message: "Couldn't read that screenshot.")
        }
        body["images"] = [url]
    } else if (message ?? "").isEmpty {
        throw NovaIntentError(message: "Give Nova a screenshot or a message.")
    }
    return body
}

enum NovaTone: String, AppEnum {
    case auto = "default", short, friendly, funny, formal, flirty, tenglish = "telugu", sorry = "apology", sayNo = "no"
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Tone"
    static var caseDisplayRepresentations: [NovaTone: DisplayRepresentation] = [
        .auto: "Auto", .short: "Short", .friendly: "Friendly", .funny: "Funny", .formal: "Formal",
        .flirty: "Flirty", .tenglish: "Tenglish", .sorry: "Sorry", .sayNo: "Say no"
    ]
}

struct DraftReplyIntent: AppIntent {
    static var title: LocalizedStringResource = "Draft Reply"
    static var description = IntentDescription("Drafts a reply from a chat screenshot or a message.")

    @Parameter(title: "Screenshot", supportedContentTypes: [.image], inputConnectionBehavior: .connectToPreviousIntentResult)
    var screenshot: IntentFile?
    @Parameter(title: "Their message")
    var message: String?
    @Parameter(title: "Person")
    var person: String?
    @Parameter(title: "Tone", default: .auto)
    var tone: NovaTone
    /// Left empty in the Shortcut. Nova fills it by asking on screen when it needs to.
    @Parameter(title: "Your answer")
    var answer: String?

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        var body = try assistBody(screenshot: screenshot, message: message, person: person)
        body["tone"] = tone.rawValue
        body["ask"] = true
        var result = try await callAssist(body)
        // At most two questions: who a new person is, then whatever the reply depends on.
        for _ in 0..<2 {
            let question = result["question"].str
            if question.isEmpty { break }
            let aboutThem = result["about"].str == "relationship"
            let askThem = "Ask them naturally", typeIt = "Type my answer"
            var choices = result["options"].arr.map(\.str).filter { !$0.isEmpty }
            if !aboutThem { choices.append(askThem) }
            choices.append(typeIt)
            let picked: String? = try await $answer.requestDisambiguation(among: choices, dialog: IntentDialog(stringLiteral: question))
            var chosen = picked ?? ""
            if chosen == typeIt {
                let typed: String? = try await $answer.requestValue(IntentDialog(stringLiteral: question))
                chosen = typed ?? ""
            }
            if result["person"].str != "Unknown" { body["person"] = result["person"].str }
            if aboutThem {
                body["relationship"] = chosen
                body["skip_intro"] = true
            } else {
                body["question"] = question
                body["answer"] = chosen == askThem ? "I'm not saying. Ask them about it naturally in the reply." : chosen
                body["ask"] = false
            }
            result = try await callAssist(body)
        }
        return .result(value: result["reply"].str)
    }
}

struct SaveContextIntent: AppIntent {
    static var title: LocalizedStringResource = "Save Chat Context"
    static var description = IntentDescription("Saves the chat in a screenshot to memory without writing a reply.")

    @Parameter(title: "Screenshot", supportedContentTypes: [.image], inputConnectionBehavior: .connectToPreviousIntentResult)
    var screenshot: IntentFile?
    @Parameter(title: "Person")
    var person: String?

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        var body = try assistBody(screenshot: screenshot, message: nil, person: person)
        body["mode"] = "context"
        let result = try await callAssist(body)
        return .result(value: result["message"].str)
    }
}

struct NovaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: DraftReplyIntent(), phrases: ["Draft a reply with \(.applicationName)"],
                    shortTitle: "Draft Reply", systemImageName: "message")
        AppShortcut(intent: SaveContextIntent(), phrases: ["Save chat context with \(.applicationName)"],
                    shortTitle: "Save Context", systemImageName: "tray.and.arrow.down")
    }
}
