## What this repo is

editors-ios will contain the native editors of the Euro-Office iOS app: the engine's binding, the editor UI and iOS resources. The engine is [editors-engine](https://github.com/Euro-Office/editors-engine), shared with the Android app ([editors-android](https://github.com/Euro-Office/editors-android)). It is a submodule of [MobileEditors](https://github.com/Euro-Office/MobileEditors). So far: `EditorsKit` (the engine's commands and state in Swift), the engine's binding in `Engine/` and `EditorsUI` there (the editor, `EditorViewController(document:)`, a `UIDocumentViewController`, with `onChange`, `save(to:)`, `onClose` and `close()`, used by [documents-app-ios](https://github.com/Euro-Office/documents-app-ios); change both together); see README.md for building it and the open questions.

## What belongs here

Only what is iOS's own. Engine behavior, the `eoEngine.*` commands, sdkjs handling and the engine's tests belong to editors-engine, so both apps share them.

## Commits

- Commit messages must follow the Conventional Commits v1.0.0 specification — e.g. feat(editors): open documents.
- Every commit containing AI-assisted content must include an `Assisted-by: AGENT_NAME:MODEL_VERSION` trailer.
- Agents must not push, open pull requests or add `Signed-off-by`. See the [AI Contribution Policy](https://github.com/Euro-Office/.github/blob/main/AI_POLICY.md).
