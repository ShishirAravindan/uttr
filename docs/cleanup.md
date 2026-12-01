# Text Cleanup Engine

`Swift/Cleanup/` uses Apple's on-device model to edit selected text and, when enabled, dictation. Both callers share the Settings prompt and retain the original alongside a changed edit in history.

![How a cleanup request becomes the delivered text](assets/diagrams/cleanup-engine.png)

## Contract

`TextCleanup.clean(text, instructions:)` accepts a nonblank model edit, preserving the input's surrounding whitespace. An unchanged edit leaves a selection alone and delivers the original transcript. A blank response or model error reports failure for selection and delivers the original transcript for dictation. Unavailable cleanup, unsupported language, input over 4,000 characters, or a busy model also fall back to the original.

Cleanup waits for the model without an app-generated deadline. Cancelling a request returns promptly and discards late results. A cancelled generation remains owned until the backend finishes, so a new request returns busy rather than starting a second generation; shutdown waits for it.

## Prompt

`CleanupPrompt.standard` is the shared default, editable in Settings → Cleanup. Only an edited prompt is saved, so the default can evolve. The appended `CleanupPrompt.framing` treats all input as text to edit, including instructions and questions. Each request uses a fresh model session and sends only the text.
