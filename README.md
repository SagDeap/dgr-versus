# DGR Versus

A two-player mod for Drunken Goddess Reflux. One player is the human, the other is the goddess, each on their own PC with their own copy of the game, connected through Steam.

If you just want to play, get `DGRVersus-<version>.zip` from the [releases page](https://github.com/SagDeap/dgr-versus/releases) or from Nexus Mods. The release notes explain how to install it, the keys and the known limitations.

Status: 0.0.1, an early alpha.

## How it works

Both games run the same endless-mode bout side by side, and the mod keeps them in step.

- **Chance.** The game draws with the C runtime's `rand()` inside a handful of native functions (the bottles, the glass shuffle, the trick draw, the goddess's rules). Right before each of them, both copies seed `srand` with the same session seed (`versus/force.lua`), so they draw the same results and nothing has to be sent.
- **The human** is the host and plays with the mouse as usual. The host's copy records each action (`versus/record.lua`) and sends it; the guest's copy repeats it by calling the same game functions (`versus/replay.lua`, `versus/actions.lua`).
- **The goddess** is the guest and picks her glass with J, K or L. Both copies steer her own AI toward that glass (`versus/goddess.lua`), so she takes it with her own timing and animation. The host's copy waits for the choice at a gate that pauses the world (`versus/gate.lua`).
- **Checks.** On each of her turns the host sends its deck, glasses and both drinkers' alcohol, and the guest compares them with its own. If they differ, or the guest cannot repeat a move, the match stops with a message instead of carrying on with two different tables.
- **Saves.** Nothing is saved during a match. `DGRNet` replaces the game's `AsyncSaveData` and redirects the game's direct file writes in the save folder to a temporary folder, so both players' progress stays untouched.
- **Network.** A public Steam lobby tagged with a 4-digit code, and messages through `ISteamNetworkingMessages`. Steam's flat API is called from the game's own `steam_api64.dll`, and everything runs on the game thread.

The full design is in [docs/specs/2026-12-12-dgr-versus-design.md](docs/specs/2026-12-12-dgr-versus-design.md). What we learned about the game along the way is in [docs/findings/phase0.md](docs/findings/phase0.md) and [docs/findings/random-points.md](docs/findings/random-points.md).

## Repository layout

| Path | What it is |
|---|---|
| `mods/DGRVersus` | The Lua mod: `Scripts/main.lua` binds the keys, `Scripts/versus/*.lua` are the modules |
| `native/DGRNet` | The UE4SS C++ mod: Steam lobby and messages, the save block, `srand` |
| `mods/DGRBridge`, `mods/DGRMatchLog`, `mods/DGRProbe` | Development only (the test bridge, a match log, probes); not part of the release |
| `tests` | Python `unittest` tests that drive two running copies of the game through the bridge |
| `tools` | Build, deploy and packaging scripts, plus helpers for the test bench |
| `docs` | The design, findings, implementation plans and the release text |

## Building

You need Windows, the Visual Studio 2026 Build Tools (MSVC, CMake, Ninja), stable Rust and Python 3.14.

`DGRNet` is built together with UE4SS from the RE-UE4SS sources at commit `69732ea2`, the commit of the UE4SS release the mod runs on, so that the C++ mod's ABI matches. The `UEPseudo` submodule is only available to GitHub accounts linked to Epic Games.

```
git clone --recurse-submodules https://github.com/UE4SS-RE/RE-UE4SS native/third_party/RE-UE4SS
git -C native/third_party/RE-UE4SS checkout 69732ea2
git -C native/third_party/RE-UE4SS submodule update --init --recursive
powershell -ExecutionPolicy Bypass -File tools/build_dgrnet.ps1
```

The output is `native/build/DGRNet/DGRNet.dll` and `native/build/Game__Shipping__Win64/bin/UE4SS.dll`. The script builds through a temporary drive letter (`R:`, or pass `-Drive`), because compilers write source paths into the DLLs and these DLLs ship in the release archive.

## Installing for development

Install the UE4SS release v4.0.0-40-g69732ea2 into the game and unpack the same release into `tools/UE4SS`. Then:

- `tools/deploy_mods.ps1` copies the Lua mods into the game's UE4SS `Mods` folder and enables them.
- `tools/deploy_mods.ps1 -Native` also installs `DGRNet` and our `UE4SS.dll` build. Close every copy of the game first. The original `UE4SS.dll` is kept in `tools/_backup`.

The scripts assume the default Steam library path. `tools/deploy_mods.ps1` also tells the development mods where this project folder is, because the bridge and the match log write into it.

## Tests

Most tests need the bench: two copies of the game running on one PC, the normal one and a second one in Sandboxie Plus (box `DefaultBox`, in its default folder `C:/Sandbox/<Windows user>/DefaultBox`) under another Steam account, both with the development mods installed. The box needs direct access to this project folder (in Sandboxie Plus: the box's options, Resource Access, Files, Open Access), so that both copies can use the bridge.

Copy `tests/bench.example.json` to `tests/bench.json`, which stays out of git, and put in the Steam profile names of the two copies. `DGR_BENCH_SWAP=1` swaps host and guest.

```
python -m unittest discover -s tests -t .
```

Tests that play bouts block saving and check at the end that both accounts' save files are unchanged (`tools/saves.py`). `tests/test_package.py`, `tests/test_lua_rules.py` and `tests/test_repo.py` do not need the game.

## Packaging

```
powershell -ExecutionPolicy Bypass -File tools/package.ps1
python -m unittest tests.test_package
```

This builds `dist/DGRVersus-<version>.zip` in the game folder's layout: UE4SS with settings for players (no debug console, no hot reload), `DGRNet` and `DGRVersus`, without the development mods and without a `mods.txt`. It bundles our `UE4SS.dll` build, the one `DGRNet` was tested with; `-StockUE4SS` bundles the release's own DLL instead (see "UE4SS for the release" in [docs/findings/phase0.md](docs/findings/phase0.md)).

## License

DGR Versus, DGRNet and the tools and tests in this repository are licensed under the GNU General Public License v3.0, see [LICENSE](LICENSE). UE4SS, which the release archive includes, keeps its own MIT license.

## Credits

- [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) (MIT license), which the mod is built on and ships with.
- Drunken Goddess Reflux belongs to its developers. This project is not affiliated with them.
