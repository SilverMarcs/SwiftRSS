//
//  ReederSpecifivView.swift
//  SwiftRSS
//
//  Created by Zabir Raihan on 21/10/2025.
//

import SwiftUI
import SwiftMediaViewer
import Reeeed

struct ReederSpecificView: View {
    let url: URL
    
    @State var extractedText: String? = nil
    @State private var showAISheet = false
    @State private var summaryModel = AISummaryModel()
    
    @Namespace private var aiTransition
    
    var body: some View {
        ReeeederView(url: url) { text in
            extractedText = text
        } imageRenderer: { url in
            SMVImage(url: url, targetSize: 1000)
        }
        .toolbar {
            ToolbarSpacer(.flexible, placement: .platformBar)
            
            ToolbarItem(placement: .platformBar) {
                Button {
                    showAISheet = true
                } label: {
                    Label("AI Summary", systemImage: "sparkles")
                }
                .disabled(extractedText == nil)
            }
            #if !os(macOS)
            .matchedTransitionSource(id: "ai-button", in: aiTransition)
            #endif
            
            ToolbarItem(placement: .platformBar) {
                ShareLink(item: url)
            }
            
            ToolbarSpacer(.fixed)
        }
        .sheet(isPresented: $showAISheet) {
            if let text = extractedText {
                AISummaryView(
                    instructions: "You are a helpful assistant that creates concise summaries of articles.",
                    prompt: "Summarize this article concisely:\n\(text)",
                    model: summaryModel
                )
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
                    #if !os(macOS)
                    .navigationTransition(.zoom(sourceID: "ai-button", in: aiTransition))
                    #endif
            }
        }
    }
}
