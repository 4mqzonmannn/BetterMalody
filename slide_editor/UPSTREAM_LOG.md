## 2026-12-11 8443e82d -> 8eb0e25e
- 8443e82dd0694462c7ea4f9773ec1c369e2b923f -> 8eb0e25e0c3581ff22440cf98c80b9fd2afe1b84
- commits:
  - 8eb0e25 Align TestPlay 3-slice note rendering with Malody FUN_003b49bc spec
  - 546aa26 Fix makeEditorState(notes: []) call in interactive plugin test
  - ff17119 Support async GetUserInput in interactive plugins and add 3-field scroll dialog
  - 08acaad Run full plugin script directly in quad ease settings test
  - 52221c1 Fix Beat.d property name in Lua54EngineTests
  - 44688f5 Add in-editor settings for quad_InOut and quad_OutIn (BEAT_DENOM, MIN_INTERVAL)
  - d8ecca2 Use makeEditorState helper in TraceWipeTests SE test
  - 9f8d8a1 Mute trace wipes in editor and TestPlay note SE (play base chart notes only)
  - 70df58f Fix PluginBridge initializer argument in TraceWipeTests
- warnings:
  - Sources/ の追加/削除/改名(build.sh は find で拾う。例外が要るか確認): A:Sources/Plugins/PluginSettings.swift 

## 2026-12-11 8eb0e25e -> a7ce42b0
- 8eb0e25e0c3581ff22440cf98c80b9fd2afe1b84 -> a7ce42b09a1af448c0c18a763dda47df615c8c56
- commits:
  - a7ce42b Fix Beat field names (m/n/d) in LayerPersistence
  - dab012d Add Layer 1 / Layer 2 editing mode with app-local persistence
- warnings:
  - Sources/ の追加/削除/改名(build.sh は find で拾う。例外が要るか確認): A:Sources/Core/LayerPersistence.swift A:Sources/Editor/EditorState+Layers.swift A:Sources/UI/LayerSwitchOverlay.swift 

