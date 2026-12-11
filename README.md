# BetterMalody

License: MIT (see [LICENSE](LICENSE))

## Credits

- **Slide editor**: the Slide mode chart editor is sheets氏's ([@sekanndopuro-code](https://github.com/sekanndopuro-code)) [Malody Slide Editor](https://github.com/sekanndopuro-code/test), embedded with the author's permission. In BetterMalody it opens in place of the built-in editor for Slide charts; test play, saving and leaving the editor go through Malody's own flow. Other modes use the BetterMalody editor.
  - The editor's source is not included in this repository. `slide_editor/ensure.sh` fetches the pinned commit (`slide_editor/UPSTREAM_SHA`) at build time.
- The embedded editor also bundles [Lua 5.4](https://www.lua.org/) (MIT) and [stb_vorbis](https://github.com/nothings/stb) (public domain / MIT).
