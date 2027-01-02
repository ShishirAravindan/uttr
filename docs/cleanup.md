# Text Cleanup Engine

`Swift/Cleanup/` uses Apple Intelligence or a user-selected local OpenAI-compatible model to edit selected text and, when enabled, dictation. Both callers share the default instruction from Settings → Instruct and retain the original alongside a changed edit in history.

![Cleanup returns edited or original text, or reports a local server failure and saves raw dictation to history](assets/diagrams/cleanup-engine.png)

## Contract

`TextCleanup.clean(text, instructions:)` accepts a nonblank model edit, preserving the input's surrounding whitespace. An unchanged edit leaves a selection alone and delivers the original transcript. An Apple model error reports failure for selection and delivers the original transcript for dictation. A local server error reports failure and saves the raw dictation in history without pasting it. Unavailable cleanup, unsupported language, input over 4,000 characters, or a busy model also fall back to the original.

Cleanup waits for the model without an app-generated deadline. Cancelling a request returns promptly and discards late results. A cancelled generation remains owned until the backend finishes, so a new request returns busy rather than starting a second generation; shutdown waits for it.

## Prompt

`CleanupPrompt.standard` is the shared default, editable in Settings → Instruct → Default instruction. Only an edited prompt is saved, so the default can evolve. The appended `CleanupPrompt.framing` treats all input as text to edit, including instructions and questions. Each request sends only the instructions and text. Apple uses a fresh model session; local requests go directly to the configured loopback server without proxies or redirects.

## Local models

Install and start LM Studio or a compatible server on this Mac. Enter its address in Settings → Advanced → Instruct endpoint → Local server (for example `http://127.0.0.1:1234/v1`). Settings → Instruct then lists the server’s models and offers Refresh models; choose Apple Intelligence to return to Apple’s model. The saved local choice remains selected if discovery fails. With LM Studio Just-in-Time loading enabled, its model list includes downloaded models and the first request loads the selected model. Otherwise load a model in LM Studio and refresh.

Only HTTP or HTTPS loopback addresses (`127.0.0.1`, `::1`, or `localhost`) are accepted. `localhost` connects to `127.0.0.1`; for HTTPS its certificate must cover that numeric address. Requests have no app-imposed generation deadline.
