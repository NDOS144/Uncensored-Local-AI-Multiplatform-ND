# ND Clean Start merge inventory

Source archive: `ND-Clean-Start-main.zip` (uploaded in the conversation)
Target: `NDOS144/Uncensored-Local-AI-Multiplatform-ND`
Integration branch: `nd-clean-start-merge`
Base branch: `nd-native-engine-integration`

## Legacy source components identified

- Native llama.cpp JNI engine in `app/src/main/cpp/ndllama.cpp`
- `ModelBackend` abstraction for load/generate/unload and backend identification
- `ModelCompatibilityChecker` and `ModelFamilyDetector` for GGUF architecture checks
- `NDAndroidTts` wrapper for Android system speech
- `NDMemoryDatabase` SQLite user-approved memory persistence/search/delete/clear
- `NDMemoryRecognizer` lightweight allow-listed memory suggestions (not automatic saving)
- Legacy Java `MainActivity` that wires model import, load, chat, speech and memory
- Model-independent architecture notes and Android release build workflow

## Merge guardrails

1. Keep the current Flutter app, current Kotlin resident foreground service, and process-wide native engine ownership.
2. Do not replace the current JNI engine or MainActivity with the legacy Java implementation wholesale.
3. Port compatible abstractions and utilities into the current Kotlin/Flutter architecture, reconcile JNI names and method signatures, and keep one native model/context owner.
4. Preserve the existing current-project model load flow, service lifecycle, serialized inference lock, and existing app UI.
5. Review legacy memory candidate extraction before wiring it to current memory; it only proposes candidates and should never persist without explicit user approval.
6. The legacy archive targets only `armeabi-v7a`; do not inherit that ABI restriction into the current multi-ABI build.
7. The archive does not include the llama.cpp checkout or model weights. Its CMake build expects a separate `llama.cpp` directory.

## Status

This branch is prepared for the source integration. The inventory is not a claim that legacy files have already been ported or that a build has passed.
