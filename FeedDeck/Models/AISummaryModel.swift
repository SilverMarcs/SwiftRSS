import Foundation
import FoundationModels
import Observation

@Observable
@MainActor
final class AISummaryModel {
    private(set) var summary = ""
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private var completedRequest: [String]?

    func generate(instructions: String, prompt: String) async {
        guard !prompt.isEmpty, completedRequest != [instructions, prompt] else { return }
        completedRequest = nil
        isLoading = true
        summary = ""
        errorMessage = nil
        defer { isLoading = false }

        do {
            let key = try OpenAIAPIKeyStore.load()
            if key.isEmpty {
                try await generateWithAppleIntelligence(instructions: instructions, prompt: prompt)
            } else {
                try await OpenAISummaryService().streamSummary(
                    instructions: instructions,
                    prompt: prompt,
                    apiKey: key
                ) { delta in
                    summary.append(delta)
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }

        if !Task.isCancelled, summary.isEmpty, errorMessage == nil {
            errorMessage = "No summary returned. Try again."
        }
        if !Task.isCancelled, !summary.isEmpty, errorMessage == nil {
            completedRequest = [instructions, prompt]
        }
    }

    private func generateWithAppleIntelligence(instructions: String, prompt: String) async throws {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .unavailable(.deviceNotEligible):
            errorMessage = "This device does not support Apple Intelligence."
            return
        case .unavailable(.appleIntelligenceNotEnabled):
            errorMessage = "Please enable Apple Intelligence in Settings to use AI Summary."
            return
        case .unavailable(.modelNotReady):
            errorMessage = "Apple Intelligence model is still downloading. Please try again later."
            return
        case .unavailable:
            errorMessage = "Apple Intelligence is not available."
            return
        case .available:
            break
        @unknown default:
            errorMessage = "Apple Intelligence is not available."
            return
        }

        // The on-device model has a 4,096-token context, so long articles are cut down to fit.
        do {
            try await streamWithAppleIntelligence(instructions: instructions, prompt: String(prompt.prefix(10_000)))
        } catch let error as LanguageModelSession.GenerationError {
            guard case .exceededContextWindowSize = error else { throw error }
            summary = ""
            try await streamWithAppleIntelligence(instructions: instructions, prompt: String(prompt.prefix(5_000)))
        }
    }

    private func streamWithAppleIntelligence(instructions: String, prompt: String) async throws {
        let session = LanguageModelSession(instructions: instructions)
        for try await partial in session.streamResponse(to: prompt) {
            try Task.checkCancellation()
            summary = partial.content
        }
    }
}
