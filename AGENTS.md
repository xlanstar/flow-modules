# Flow Modules

Flow's official modules, one folder each with its own package, `flowmodule.json`, `LICENSE`, and version. In the Flow repository, `docs/architecture/modules.md#official-modules` covers the design and `docs/module-sdk.md` the SDK.

## Conventions

- Module ids are `dev.lanstar.<name>`. Ids of components, node types, and Properties start with the module id and `.`
- Use only the public API of the module SDK. Add what it lacks to the SDK in Flow; don't work around it here
- `encode` runs on the Render thread every frame: never block, lock, or allocate memory in it
- Move code or scripts to `Shared/` only when two or more modules use them, and add no flags for single modules
- Symlinks compile `Shared/`'s `Sources/`, `Shaders/`, and `Tests/` into each module's own target, so its classes have a different name in each module. After changing them, check every module. After changing `Shared/Sources/` or `Shared/Shaders/`, release a new version of every affected module already published
- Change generated files only through the script that writes them. Don't commit downloaded shaders or reference pictures
- Before adding a third-party shader or model, check its license and put its notice in the module's `LICENSE`. `LICENSE.txt` is a symlink to `Shared/LICENSE-flow-module-sdk.txt`; both are packed
- Before committing, run `scripts/check.sh [<module>...]`: what CI runs, plus the tests that need a GPU. See the README for `FLOW_SDK`. Run a module's `scripts/make-goldens.py` first, or the comparisons are skipped
- Tests skip by capability and say why, never by whether they run in CI
- Write docs and comments in English and keep them short. Implementation comments say only why
