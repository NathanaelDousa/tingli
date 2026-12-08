import Foundation

// The same executable also runs as the hidden transcriber (`--transcribe`)
// and, for development, as a command-line test of it (`--transcribe-test`).
MainActor.assumeIsolated { TranscriberHelper.runIfRequested() }
TranscribeTest.runIfRequested()
MainActor.assumeIsolated { ToneTest.runIfRequested() }
// Before anything reads settings: bring over data from when the app was called Translator.
LegacyMigration.runIfNeeded()
TingliApp.main()
