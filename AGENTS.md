# Retongue agent rules

These rules apply to the whole repository.

## Product boundaries

- Retongue is a macOS input method. Keep the Rust core platform-independent. Keychain, windows, and event handling belong to the Swift shell.
- The typing path must remain local and must never wait for translation.
- Translate in place in the current marked text. Commit only on user confirmation, except for same-language selection and focus changes as specified below.
- Use only the user's selections and readings in the current composition, or the explicit selection for translation and polishing. macOS may read a newly selected full field for automatic translation only when enabled, active, idle and safe. Check the selection and document lengths before reading, wait for 500 ms of stability, and read only the selected range. Never read unselected history. Do not replace a selection without confirmation.
- On deactivation or focus change, resolve any active reading to the current candidate, commit the visible text once, cancel translation, and clear the composition. For same-language input and output, commit the selection directly without AI.
- Never process or send secure input. Cancel pending work and clear context on secure input.
- Never persist or log original text, readings, or translations. Never log API keys.

## Lifecycle invariants

- The app owns the global librime runtime; each `IMKInputController` owns one librime session.
- Leave Command shortcuts to the host. During active translation composition only, handle plain Command-V when a valid single-line paste can be inserted into the current sentence. Idle Command-V belongs to the host. Read the clipboard only on explicit paste actions.
- A stale translation revision must never update the panel or insert text.
- `deactivateServer` must leave no marked text or visible panel behind.
- Keep all librime-owned allocation/free pairs inside the C bridge.
- Use the user's own cloud AI key. Settings must identify the HTTPS service receiving the selected text and reading. Store the key in Keychain only and pass it to the core in memory.

## Development

- Keep the Retongue product version at 0.0.4 for all internal changes and builds until the owner explicitly requests a new version.
- Add a failing focused test/check before changing state-machine behavior.
- Run both `retongue-core-checks` and `retongue-rime-checks` after input changes.
- Build only the Chinese Retongue input method. Do not package the English input method or Apple Translation setup utility.
- Do not copy GPL code or dictionaries. Keep LGPL dictionaries unmodified as separate files. Exclude jyut6ping3.maps.
- Preserve upstream license files and notices for all vendored/submodule data.
